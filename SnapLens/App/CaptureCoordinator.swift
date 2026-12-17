import AppKit
import ScreenCaptureKit

final class CaptureCoordinator: ObservableObject {
    private let state: AppState
    private var overlay: SelectionOverlayController?
    private var recorder: ScreenRecorder?
    private var pendingMode: Mode = .screenshot
    private var durationTimer: Timer?
    // Hard cap: stop a recording automatically after this many seconds so a
    // forgotten recording can't grow without bound.
    private let maxRecordingSeconds: TimeInterval = 600   // 10 minutes
    // Set synchronously the moment a recording is requested, before the stream
    // finishes starting (which is async). Prevents a second toggle from starting
    // a duplicate recording during that window.
    private var recordingActive = false
    // If a stop arrives before the recorder finishes its async start-up, we
    // remember it and stop as soon as the recorder is assigned. Without this the
    // stop is a no-op (recorder still nil), the stream keeps writing, and the
    // file never gets a moov atom → corrupt.
    private var stopRequested = false

    private var annotator: AnnotationController?
    private var scrollSession: ScrollCaptureSession?

    enum Mode { case screenshot, record, scroll }

    init(state: AppState) {
        self.state = state
        // Any action picked from the corner preview means "done editing":
        // close the drawing tools first (marks already drawn are kept, since
        // every stroke is saved right away), then run the action.
        func done(_ run: @escaping (CaptureCoordinator, URL) -> Void) -> (URL) -> Void {
            return { [weak self] url in
                guard let self = self else { return }
                self.annotator?.close(returnFocus: true)
                run(self, url)
            }
        }
        CapturePreview.actions = .init(
            open: done { $0.openCapture($1) },
            copy: done { $0.copyCapture($1) },
            copyPath: done { $0.copyPath($1) },
            saveTo: { [weak self] url, dir in
                guard let self = self else { return false }
                self.annotator?.close(returnFocus: true)
                return self.saveCopy(url, to: dir) != nil
            },
            share: done { $0.shareCapture($1) },
            reveal: done { $0.revealCapture($1) },
            trash: done { $0.trashCapture($1) })
    }

    func start() {
        Notifier.requestPermission()
    }

    func stop() {
        recorder?.stop()
    }

    // MARK: - Entry points (menu / hotkeys)

    func startScreenshot() {
        guard overlay == nil, scrollSession == nil else { return }
        annotator?.close()
        presentOverlay(mode: .screenshot)
    }

    /// Starts a scrolling capture, or finishes the one that is running.
    func toggleScrollCapture() {
        if let session = scrollSession {
            session.finish()
            return
        }
        guard overlay == nil, !recordingActive else { return }
        annotator?.close()
        presentOverlay(mode: .scroll)
    }

    func toggleRecording() {
        if recordingActive {
            stopRecording()
        } else {
            startRecording()
        }
    }

    func startRecording() {
        guard overlay == nil, !recordingActive, scrollSession == nil else { return }
        annotator?.close()
        presentOverlay(mode: .record)
    }

    func stopRecording() {
        guard recordingActive else { return }
        recordingActive = false
        durationTimer?.invalidate()
        durationTimer = nil
        if let recorder = recorder {
            recorder.stop()
        } else {
            // Recorder still starting up — stop it the moment it's ready.
            stopRequested = true
        }
        // UI flips off when the file finishes; show a saving hint meanwhile.
        Notifier.notify(title: "SnapLens", body: "Saving recording…")
    }

    // MARK: - Recent captures (menu actions)

    func copyCapture(_ url: URL) {
        let image = ShareUploader.canShare(url) ? NSImage(contentsOf: url) : nil
        Clipboard.copy(image: image, fileURL: url,
                       copyImage: image != nil, copyFile: true)
        state.flash("Copied")
    }

    /// Puts the file's full path on the clipboard as text.
    func copyPath(_ url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url.path, forType: .string)
        state.flash("Path copied")
    }

    /// Copies the capture into ~/Documents, ~/Pictures, or ~/Downloads (handy for email
    /// attachments). Keeps the name; adds "-2", "-3"… if it already exists.
    /// Returns the new file, or nil on failure.
    @discardableResult
    func saveCopy(_ url: URL, to dir: FileManager.SearchPathDirectory) -> URL? {
        let fm = FileManager.default
        guard let folder = fm.urls(for: dir, in: .userDomainMask).first else { return nil }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var dest = folder.appendingPathComponent(url.lastPathComponent)
        var counter = 2
        while fm.fileExists(atPath: dest.path) {
            dest = folder.appendingPathComponent("\(base)-\(counter)").appendingPathExtension(ext)
            counter += 1
        }
        do {
            try fm.copyItem(at: url, to: dest)
            state.flash("Saved to \(folder.lastPathComponent)")
            return dest
        } catch {
            Notifier.error("Could not save to \(folder.lastPathComponent): \(error.localizedDescription)")
            return nil
        }
    }

    func openCapture(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func revealCapture(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func trashCapture(_ url: URL) {
        NSWorkspace.shared.recycle([url]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.state.refreshRecent() }
        }
    }

    /// Uploads the image and puts its public link on the clipboard.
    /// A saved link is reused only when the file has not changed since and the
    /// link still opens; otherwise the image is uploaded again.
    func shareCapture(_ url: URL) {
        let key = url.path
        guard ShareUploader.canShare(url) else {
            Notifier.error("Only images can be shared as a link.")
            return
        }
        guard !state.sharing.contains(key) else { return }
        let thumb = ThumbnailCache.shared.cached(for: url)

        if let link = state.shareLinks[key], !fileChangedSinceShare(url) {
            state.sharing.insert(key)
            let panel = ShareLinkPanel.showUploading(thumbnail: thumb)
            panel.setChecking()
            wirePanel(panel, url: url)
            let proxy = state.proxySettings
            Task { @MainActor [weak self] in
                let alive = await ShareUploader.isAlive(link, proxy: proxy)
                guard let self = self else { return }
                self.state.sharing.remove(key)
                if alive {
                    self.copyLink(link)
                    panel.finish(link: link, canRemove: ShareUploader.canDelete(link))
                } else {
                    self.state.shareLinks[key] = nil      // dead: upload again
                    self.shareCapture(url)
                }
            }
            return
        }
        state.shareLinks[key] = nil
        guard confirmFirstShare() else { return }

        state.sharing.insert(key)
        state.flash("Uploading…")
        let panel = ShareLinkPanel.showUploading(thumbnail: thumb)
        wirePanel(panel, url: url)
        if thumb == nil {
            Task { @MainActor in
                if let t = await ThumbnailCache.shared.thumbnail(for: url) {
                    panel.updateThumbnail(t)
                }
            }
        }
        let proxy = state.proxySettings
        let options = state.shareOptions
        let stamp = modificationDate(url)
        Task { [weak self] in
            let result: Result<ShareResult, Error>
            do {
                result = .success(try await ShareUploader.upload(
                    fileURL: url, proxy: proxy, options: options,
                    progress: { host, fraction in panel.setProgress(host: host, fraction: fraction) }))
            } catch {
                result = .failure(error)
            }
            await MainActor.run {
                guard let self = self else { return }
                self.state.sharing.remove(key)
                switch result {
                case .success(let share):
                    self.state.shareLinks[key] = share.link
                    self.saveShareStamp(stamp, for: key)
                    self.copyLink(share.link)
                    panel.finish(link: share.link, host: share.host,
                                 canRemove: share.deleteURL != nil)
                case .failure(let error):
                    self.state.flash("Share failed")
                    panel.fail(error.localizedDescription)
                }
            }
        }
    }

    private func wirePanel(_ panel: ShareLinkPanel, url: URL) {
        panel.selectHost(state.shareProvider)
        // Another host from the share window: becomes the default and
        // uploads this image there now.
        panel.onChangeHost = { [weak self] id in
            guard let self = self, !self.state.sharing.contains(url.path) else { return }
            self.state.shareProvider = id
            if id != "auto" { self.state.shareFallback = false }
            self.state.shareLinks[url.path] = nil
            self.shareCapture(url)
        }
        panel.onRetry = { [weak self] in
            self?.state.shareLinks[url.path] = nil
            self?.shareCapture(url)
        }
        panel.onRemove = { [weak self, weak panel] link in
            guard let self = self else { return }
            let proxy = self.state.proxySettings
            Task { @MainActor in
                do {
                    try await ShareUploader.deleteFromWeb(link, proxy: proxy)
                    if self.state.shareLinks[url.path] == link {
                        self.state.shareLinks[url.path] = nil
                    }
                    panel?.removed()
                    self.state.flash("Removed from web")
                } catch {
                    panel?.removeFailed(error.localizedDescription)
                }
            }
        }
    }

    // File modification date at share time, so an edited image gets a new upload.
    private static let shareStampsKey = "shareFileStamps"

    private func modificationDate(_ url: URL) -> Double {
        ((try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSince1970) ?? 0
    }

    private func saveShareStamp(_ stamp: Double, for key: String) {
        var all = UserDefaults.standard.dictionary(forKey: Self.shareStampsKey) as? [String: Double] ?? [:]
        all[key] = stamp
        UserDefaults.standard.set(all, forKey: Self.shareStampsKey)
    }

    private func fileChangedSinceShare(_ url: URL) -> Bool {
        let all = UserDefaults.standard.dictionary(forKey: Self.shareStampsKey) as? [String: Double] ?? [:]
        // No stamp (shared by an older version): treat as unchanged.
        guard let saved = all[url.path] else { return false }
        return abs(saved - modificationDate(url)) > 0.5
    }

    private func copyLink(_ link: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(link, forType: .string)
        state.flash("Link copied")
    }

    /// One-time warning: a shared image is public and cannot be removed.
    private func confirmFirstShare() -> Bool {
        let key = "shareWarningAccepted"
        if UserDefaults.standard.bool(forKey: key) { return true }
        let alert = NSAlert()
        alert.messageText = "Share this image with a public link?"
        alert.informativeText = "The image is uploaded to a free image host (sxcu.net, pixhost.to or freeimage.host). Anyone with the link can see it, and it cannot be deleted later. You will not be asked again."
        alert.addButton(withTitle: "Share")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        UserDefaults.standard.set(true, forKey: key)
        return true
    }

    // MARK: - Overlay

    private func presentOverlay(mode: Mode) {
        let controller = SelectionOverlayController()
        controller.delegate = self
        pendingMode = mode
        overlay = controller
        if mode == .screenshot {
            Task { @MainActor [weak self] in
                Permissions.requestScreenCapture()
                let screens = NSScreen.screens
                let frames = await ScreenshotCapture.freeze(screens)
                guard let self, self.overlay === controller else { return }
                guard let frames, screens == NSScreen.screens else {
                    self.overlay = nil
                    self.reportScreenshotFailure()
                    return
                }
                controller.frozenFrames = frames
                controller.show()
                Timing.mark("frozen overlay windows ordered front")
            }
            return
        }
        controller.show()
        Timing.mark("overlay windows ordered front")
        // Permission check talks to a system service and can be slow, so it
        // runs after the overlay is already on screen.
        DispatchQueue.main.async { Permissions.requestScreenCapture() }
    }

    // MARK: - Selection result

    private func handleSelection(screen: NSScreen, rect: NSRect) {
        switch pendingMode {
        case .screenshot:
            guard let id = screen.displayID, let frame = overlay?.frozenFrames[id],
                  let image = frame.crop(rect) else {
                reportScreenshotFailure()
                return
            }
            saveScreenshot(image, screen: screen, rect: rect)
        case .record:
            confirmThenStartVideo(screen: screen, rect: rect)
        case .scroll:
            startScrollSession(screen: screen, rect: rect)
        }
    }

    // Ask the user to confirm before a recording begins. Cancel aborts cleanly
    // without touching recorder state.
    private func confirmThenStartVideo(screen: NSScreen, rect: NSRect) {
        let alert = NSAlert()
        alert.messageText = "Start recording?"
        alert.informativeText = "Recording stops automatically after 10 minutes."
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            startVideo(screen: screen, rect: rect)
        }
    }

    // MARK: - Screenshot

    private func reportScreenshotFailure() {
        if !Permissions.hasScreenCapture {
            Notifier.error("Grant Screen Recording access to SnapLens in System Settings.")
            Permissions.openScreenCaptureSettings()
        } else {
            Notifier.error("Could not capture the screen.")
        }
    }

    private func performScreenshot(screen: NSScreen, rect: NSRect, windowID: CGWindowID) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let image = await ScreenshotCapture.captureWindow(id: windowID) else {
                self.reportScreenshotFailure()
                return
            }
            self.saveScreenshot(image, screen: screen, rect: rect)
        }
    }

    // MARK: - Scrolling screenshot

    private func startScrollSession(screen: NSScreen, rect: NSRect) {
        let session = ScrollCaptureSession()
        session.onFinish = { [weak self] image in
            guard let self = self else { return }
            self.scrollSession = nil
            if let image = image {
                self.saveScreenshot(image, screen: nil, rect: .zero)
            }
        }
        scrollSession = session
        session.start(screen: screen, rect: rect)
    }

    /// Saves + copies at once. Then, for normal screenshots, shows the drawing
    /// tools on top of the captured area; each drawing change re-saves and
    /// re-copies the same file.
    private func saveScreenshot(_ image: NSImage, screen: NSScreen?, rect: NSRect) {
        do {
            try CaptureStorage.ensureFolder(state.saveFolder)
            let url = CaptureStorage.newURL(for: "png", in: state.saveFolder)
            try CaptureStorage.writePNG(image, to: url)

            Clipboard.copy(image: image, fileURL: url,
                           copyImage: state.copyImageToClipboard,
                           copyFile: state.copyFileToClipboard)

            state.lastCaptureURL = url
            state.refreshRecent()
            CapturePreview.show(image: image, url: url, copied: copiedToClipboard,
                                screen: screen)
            Notifier.notify(title: "Screenshot copied", body: url.lastPathComponent, openURL: url)
            if state.revealInFinder {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else if state.showDrawingTools, let screen = screen {
                showDrawingTools(image: image, screen: screen, rect: rect, url: url)
            }
        } catch {
            Notifier.error("Failed to save screenshot: \(error.localizedDescription)")
        }
    }

    /// True when settings put something on the clipboard after a capture.
    private var copiedToClipboard: Bool {
        state.copyImageToClipboard || state.copyFileToClipboard
    }

    private func showDrawingTools(image: NSImage, screen: NSScreen, rect: NSRect, url: URL) {
        let controller = AnnotationController()
        controller.onImageChanged = { [weak self] edited in
            guard let self = self else { return }
            do {
                try CaptureStorage.writePNG(edited, to: url)
                Clipboard.copy(image: edited, fileURL: url,
                               copyImage: self.state.copyImageToClipboard,
                               copyFile: self.state.copyFileToClipboard)
                CapturePreview.update(image: edited, url: url,
                                      copied: self.copiedToClipboard)
            } catch {
                Notifier.error("Failed to save drawing: \(error.localizedDescription)")
            }
        }
        controller.onShare = { [weak self] in self?.shareCapture(url) }
        controller.onClosed = { [weak self, weak controller] in
            if self?.annotator === controller { self?.annotator = nil }
        }
        annotator = controller
        controller.show(image: image, screen: screen, rect: rect)
    }

    // MARK: - Video

    private func startVideo(screen: NSScreen, rect: NSRect) {
        guard let displayID = screen.displayID else {
            Notifier.error("Could not identify the display.")
            return
        }

        do {
            try CaptureStorage.ensureFolder(state.saveFolder)
        } catch {
            Notifier.error("Could not create save folder.")
            return
        }

        // Mark active synchronously so a quick second toggle stops (not restarts).
        recordingActive = true

        let url = CaptureStorage.newURL(for: "mp4", in: state.saveFolder)
        let scale = screen.backingScaleFactor

        Task { [weak self] in
            guard let self = self else { return }
            do {
                let content = try await SCShareableContent.current
                guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                    await MainActor.run {
                        self.recordingActive = false
                        Notifier.error("Display not available for recording.")
                    }
                    return
                }

                // Exclude SnapLens's own windows (selection overlay) so the gray
                // dim never appears in the recording.
                let ownBundleID = Bundle.main.bundleIdentifier
                let excluded = content.windows.filter {
                    $0.owningApplication?.bundleIdentifier == ownBundleID
                }

                let recorder = ScreenRecorder()
                recorder.onFinish = { [weak self] result in
                    DispatchQueue.main.async {
                        self?.handleRecordingFinish(result)
                    }
                }
                try recorder.start(display: display,
                                   excludingWindows: excluded,
                                   region: CGRect(x: rect.minX, y: rect.minY,
                                                  width: rect.width, height: rect.height),
                                   scaleFactor: scale,
                                   outputURL: url,
                                   showsCursor: self.state.showCursor)

                await MainActor.run {
                    self.recorder = recorder
                    // A stop may have been requested while the stream was still
                    // starting — honor it now instead of leaving it running.
                    if self.stopRequested {
                        self.stopRequested = false
                        recorder.stop()
                        return
                    }
                    self.state.isRecording = true
                    self.state.recordingDuration = 0
                    self.startDurationTimer()
                    Notifier.notify(title: "Recording started", body: "Press ⌘⇧7 to stop.")
                }
            } catch {
                await MainActor.run {
                    self.recordingActive = false
                    Notifier.error("Recording failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func handleRecordingFinish(_ result: Result<URL, Error>) {
        recordingActive = false
        stopRequested = false
        state.isRecording = false
        durationTimer?.invalidate()
        durationTimer = nil

        switch result {
        case .success(let url):
            Clipboard.copy(image: nil, fileURL: url,
                           copyImage: false,
                           copyFile: state.copyFileToClipboard)
            state.lastCaptureURL = url
            state.refreshRecent()
            Notifier.notify(title: "Recording saved", body: url.lastPathComponent, openURL: url)
            if state.revealInFinder {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        case .failure(let error):
            Notifier.error("Recording failed: \(error.localizedDescription)")
        }
        recorder = nil
    }

    private func startDurationTimer() {
        durationTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.state.recordingDuration += 1
                if self.state.recordingDuration >= self.maxRecordingSeconds {
                    Notifier.notify(title: "SnapLens",
                                    body: "Recording reached the 10-minute limit — stopping.")
                    self.stopRecording()
                }
            }
        }
    }
}

extension CaptureCoordinator: SelectionOverlayDelegate {
    func overlayDidComplete(screen: NSScreen, rect: NSRect) {
        defer { overlay = nil }
        handleSelection(screen: screen, rect: rect)
    }

    func overlayDidPickWindow(id: CGWindowID, screen: NSScreen, rect: NSRect) {
        overlay = nil
        switch pendingMode {
        case .screenshot:
            performScreenshot(screen: screen, rect: rect, windowID: id)
        case .record, .scroll:
            // These work on a screen region: use the visible part of the window.
            let visible = rect.intersection(NSRect(origin: .zero, size: screen.frame.size))
            guard !visible.isNull, visible.width >= 5, visible.height >= 5 else { return }
            handleSelection(screen: screen, rect: visible.integral)
        }
    }

    func overlayDidCancel() {
        overlay = nil
    }
}
