import AppKit
import ScreenCaptureKit

/// Scrolling screenshot: we scroll the page inside the selected region, keep
/// taking frames, and join them into one tall image. It stops by itself at the
/// end of the page.
///
/// Scrolling other apps needs the Accessibility permission. Without it the
/// user scrolls by hand and presses Done.
///
/// Shows a frame around the region and a small bar with Done / Cancel. Both are
/// SnapLens windows, so they are excluded from the capture.
final class ScrollCaptureSession {
    /// Called once on the main thread. `nil` = cancelled or failed.
    var onFinish: ((NSImage?) -> Void)?

    private var borderWindow: NSWindow?
    private var barWindow: NSWindow?
    private var label: NSTextField?
    private var task: Task<Void, Never>?
    private var cancelled = false
    private var auto = false
    private var manualButton: NSButton?
    private var completed = false

    /// Hard cap so a forgotten session cannot eat all memory.
    private static let maxPixelRows = 30_000

    /// `rect` is in points, top-left origin, relative to `screen`.
    func start(screen: NSScreen, rect: NSRect) {
        guard rect.height >= 40, rect.width >= 32 else {
            Notifier.error("Select a larger region so scrolling frames can overlap.")
            onFinish?(nil)
            return
        }
        let auto = Permissions.hasAccessibility(prompt: true)
        showWindows(screen: screen, rect: rect, auto: auto)

        // Middle of the region in global screen coordinates (top-left origin).
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let center = CGPoint(x: screen.frame.minX + rect.midX,
                             y: primaryHeight - screen.frame.maxY + rect.midY)
        // Bring the app under the region to the front. Same effect as a click,
        // but it cannot press a link or a button by accident.
        Self.activateApp(at: center)
        if auto {
            // Scroll events go to the window under the pointer.
            CGWarpMouseCursorPosition(center)
        }
        // One scroll step, in points. Small enough to keep a big overlap.
        let firstStep = max(1, min(Int(rect.height * 0.15), 120))

        let scale = screen.backingScaleFactor
        let displayID = screen.displayID
        task = Task.detached(priority: .userInitiated) { [weak self] in
            var stitcher: ScrollStitcher?
            // Small wait so our own windows are on screen before we list the
            // windows to exclude.
            try? await Task.sleep(nanoseconds: 120_000_000)

            var driver = ScrollDriver(step: firstStep)
            var wasAutomatic = auto
            var waitingForOverlap = false
            var failures = 0
            var failure: String?

            if let displayID = displayID,
               let (filter, config) = await ScreenshotCapture.makeFilter(displayID: displayID,
                                                                         rect: rect, scale: scale) {
                capture: while !Task.isCancelled {
                    if let frame = try? await SCScreenshotManager.captureImage(
                        contentFilter: filter, configuration: config) {
                        failures = 0
                        if stitcher == nil {
                            stitcher = ScrollStitcher(width: frame.width, height: frame.height,
                                                      colorSpace: frame.colorSpace)
                        }
                        guard let s = stitcher else { break }
                        let status = s.add(frame)
                        let total = s.totalHeight
                        if Task.isCancelled { break }
                        let enabled = await MainActor.run {
                            self?.update(status: status, totalRows: total)
                            return self?.auto == true
                        }
                        if total >= ScrollCaptureSession.maxPixelRows {
                            failure = "Reached the capture height limit. Saved the rows captured so far."
                            break
                        }
                        if enabled && !wasAutomatic {
                            driver = ScrollDriver(step: max(1, firstStep / 2))
                            waitingForOverlap = true
                        }
                        wasAutomatic = enabled
                        if enabled {
                            if waitingForOverlap, case .lost = status {
                                await MainActor.run { self?.label?.stringValue = "Scroll up to resume automatically" }
                                try? await Task.sleep(nanoseconds: 45_000_000)
                                continue capture
                            }
                            let observation: ScrollStitcher.Status = waitingForOverlap ? .first : status
                            waitingForOverlap = false
                            switch driver.next(observation, now: ProcessInfo.processInfo.systemUptime) {
                            case .wait: break
                            case .scroll(let points):
                                for pulse in ScrollDriver.pulses(for: points) {
                                    guard !Task.isCancelled, await MainActor.run(body: { self?.auto == true }) else { break }
                                    Self.scroll(by: pulse, at: center)
                                    try? await Task.sleep(nanoseconds: 12_000_000)
                                }
                                continue capture
                            case .finish: break capture
                            case .manual:
                                wasAutomatic = false
                                await MainActor.run { self?.setAutomatic(false) }
                            }
                        }
                    } else {
                        failures += 1
                        if failures >= 5 {
                            failure = "Screen capture interrupted. Check Screen Recording access."
                            break
                        }
                    }
                    try? await Task.sleep(nanoseconds: 45_000_000)
                }
            } else {
                failure = "Could not start scrolling capture. Check Screen Recording access."
            }

            var image: NSImage?
            if let cg = stitcher?.makeImage() {
                image = NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / scale,
                                                          height: CGFloat(cg.height) / scale))
            }
            let result = image
            let warning = failure
            await MainActor.run {
                if let warning, self?.cancelled == false { Notifier.error(warning) }
                self?.complete(result)
            }
        }
    }

    /// Scrolls the window under the pointer. Positive = down.
    private static func scroll(by points: Int, at center: CGPoint) {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                  wheelCount: 1, wheel1: Int32(-points),
                                  wheel2: 0, wheel3: 0) else { return }
        event.location = center
        event.post(tap: .cghidEventTap)
    }

    /// Activates the app that owns the front window at `point`.
    private static func activateApp(at point: CGPoint) {
        let own = ProcessInfo.processInfo.processIdentifier
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list {                       // front to back
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != own,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.contains(point) else { continue }
            NSRunningApplication(processIdentifier: pid)?.activate()
            return
        }
        NSApp.deactivate()
    }

    /// Stop and keep the result.
    func finish() {
        task?.cancel()
    }

    /// Stop and throw the result away.
    func cancel() {
        cancelled = true
        task?.cancel()
    }

    private func complete(_ image: NSImage?) {
        guard !completed else { return }
        completed = true
        borderWindow?.orderOut(nil)
        barWindow?.orderOut(nil)
        borderWindow = nil
        barWindow = nil
        onFinish?(cancelled ? nil : image)
    }

    private func update(status: ScrollStitcher.Status, totalRows: Int) {
        switch status {
        case .lost:
            label?.stringValue = auto ? "Finding overlap…" : "Scroll up slowly to reconnect"
        default:
            label?.stringValue = auto ? "Scrolling… \(totalRows) px"
                                      : "Scroll down slowly · \(totalRows) px"
        }
    }

    // MARK: - Windows

    private func showWindows(screen: NSScreen, rect: NSRect, auto: Bool) {
        self.auto = auto
        let sf = screen.frame
        let region = NSRect(x: sf.minX + rect.minX, y: sf.maxY - rect.maxY,
                            width: rect.width, height: rect.height)

        // Frame drawn just outside the region. Click-through.
        let pad: CGFloat = 3
        let border = NSWindow(contentRect: region.insetBy(dx: -pad, dy: -pad),
                              styleMask: .borderless, backing: .buffered, defer: false)
        configure(border)
        border.ignoresMouseEvents = true
        let frameView = NSView(frame: NSRect(origin: .zero, size: border.frame.size))
        frameView.wantsLayer = true
        frameView.layer?.borderWidth = 2
        frameView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        border.contentView = frameView
        border.orderFrontRegardless()
        borderWindow = border

        // Control bar.
        let text = NSTextField(labelWithString: auto ? "Scrolling… 0 px" : "Scroll down slowly · 0 px")
        text.textColor = .white
        text.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        text.translatesAutoresizingMaskIntoConstraints = false
        text.widthAnchor.constraint(equalToConstant: 215).isActive = true
        label = text

        let done = NSButton(title: "Done", target: self, action: #selector(doneClicked))
        done.bezelStyle = .rounded
        done.keyEquivalent = "\r"
        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelClicked))
        cancelButton.bezelStyle = .rounded

        let manual = NSButton(title: "Manual", target: self, action: #selector(toggleAutomatic))
        manual.bezelStyle = .rounded
        manual.toolTip = "Stop automatic scrolling and continue by hand"
        manualButton = manual
        manual.isHidden = !auto
        let stack = NSStackView(views: [text, manual, done, cancelButton])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 8)
        let size = stack.fittingSize
        stack.frame = NSRect(origin: .zero, size: size)

        let gap: CGFloat = 8
        var origin = NSPoint(x: region.minX, y: region.minY - gap - size.height)
        if origin.y < sf.minY {
            origin.y = region.maxY + gap
            if origin.y + size.height > sf.maxY { origin.y = region.maxY - gap - size.height }
        }
        origin.x = max(sf.minX, min(origin.x, sf.maxX - size.width))

        let bar = NSPanel(contentRect: NSRect(origin: origin, size: size),
                          styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        configure(bar)
        bar.appearance = NSAppearance(named: .darkAqua)
        let box = NSView(frame: NSRect(origin: .zero, size: size))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor(calibratedWhite: 0.13, alpha: 0.96).cgColor
        box.layer?.cornerRadius = 8
        box.addSubview(stack)
        bar.contentView = box
        bar.orderFrontRegardless()
        barWindow = bar
    }

    private func configure(_ window: NSWindow) {
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovable = false
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    @objc private func toggleAutomatic() {
        setAutomatic(!auto)
    }

    private func setAutomatic(_ enabled: Bool) {
        auto = enabled
        manualButton?.title = enabled ? "Manual" : "Resume"
        manualButton?.toolTip = enabled ? "Continue by hand" : "Resume automatic scrolling"
        label?.stringValue = enabled ? "Checking overlap…" : "Scroll slowly, then click Done"
    }

    @objc private func doneClicked() { finish() }
    @objc private func cancelClicked() { cancel() }
}
