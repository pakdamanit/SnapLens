import SwiftUI

struct MenuView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var coordinator: CaptureCoordinator
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("SnapLens").font(.headline)
                Text("v\(appVersion)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if state.isRecording {
                    Label(durationText(state.recordingDuration),
                          systemImage: "record.circle.fill")
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            }

            Divider()

            menuButton("Capture Region",
                       systemImage: "camera.viewfinder",
                       shortcut: "⌘⇧1") {
                closeMenuThen { coordinator.startScreenshot() }
            }

            menuButton("Capture Scrolling Region",
                       systemImage: "arrow.up.and.down.text.horizontal",
                       shortcut: "⌘⇧9") {
                closeMenuThen { coordinator.toggleScrollCapture() }
            }

            if state.isRecording {
                // No Stop button — stopping from the menu is unreliable (the
                // popover dismissal races the recorder finalize and corrupts the
                // file). Stop with the hotkey instead.
                HStack {
                    Label("Recording…", systemImage: "record.circle.fill")
                        .foregroundStyle(.red)
                    Spacer()
                    Text("Press ⌘⇧2 to stop")
                        .foregroundStyle(.secondary)
                        .font(.caption.monospaced())
                }
                .padding(.vertical, 4)
            } else {
                menuButton("Record Region",
                           systemImage: "video.fill",
                           shortcut: "⌘⇧2") {
                    closeMenuThen { coordinator.toggleRecording() }
                }
            }

            if !state.recentCaptures.isEmpty {
                Divider()
                HStack {
                    Text("Recent").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if let message = state.menuMessage {
                        Text(message).font(.caption).foregroundStyle(.tint)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(84), spacing: 6), count: 3),
                          spacing: 6) {
                    ForEach(state.recentCaptures, id: \.self) { url in
                        CaptureTile(url: url)
                    }
                }
            }

            Divider()

            menuButton("Open Captures Folder",
                       systemImage: "folder",
                       shortcut: nil) {
                NSWorkspace.shared.open(state.saveFolder)
            }

            menuButton("Settings…",
                       systemImage: "gearshape",
                       shortcut: nil) {
                openSettings()
            }

            menuButton("About SnapLens",
                       systemImage: "info.circle",
                       shortcut: nil) {
                closeMenuThen { showAbout() }
            }

            Divider()

            menuButton("Quit SnapLens",
                       systemImage: "power",
                       shortcut: "⌘Q") {
                NSApp.terminate(nil)
            }
        }
        .padding(12)
        .frame(width: 288)
        .onAppear { state.refreshRecent() }
    }

    /// Closes the menu bar popup first, then runs `work`. Without this the
    /// popup stays on screen on top of the capture overlay.
    private func closeMenuThen(_ work: @escaping () -> Void) {
        for window in NSApp.windows
        where window.isVisible && window.className.contains("MenuBarExtra") {
            window.close()
        }
        DispatchQueue.main.async(execute: work)
    }

    @ViewBuilder
    private func menuButton(_ title: String,
                            systemImage: String,
                            shortcut: String?,
                            tint: Color? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: systemImage)
                    .foregroundStyle(tint ?? .primary)
                Spacer()
                if let shortcut = shortcut {
                    Text(shortcut)
                        .foregroundStyle(.secondary)
                        .font(.caption.monospaced())
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 4)
    }

    /// Standard macOS About panel with a short credit to the author.
    private func showAbout() {
        let credits = NSMutableAttributedString(
            string: "Created by Hamed Pakdaman\n\n",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 12),
                         .foregroundColor: NSColor.labelColor])
        credits.append(NSAttributedString(
            string: "A small menu bar app for screenshots, scrolling captures, screen recording, drawing and share links.",
            attributes: [.font: NSFont.systemFont(ofSize: 11),
                         .foregroundColor: NSColor.secondaryLabelColor]))
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        credits.addAttribute(.paragraphStyle, value: center,
                             range: NSRange(location: 0, length: credits.length))

        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: credits,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "© 2026 Hamed Pakdaman",
        ])
    }

    private func durationText(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}

/// One recent capture in the menu. Click = copy. Hover = quick actions.
private struct CaptureTile: View {
    let url: URL
    @EnvironmentObject var state: AppState
    @EnvironmentObject var coordinator: CaptureCoordinator
    @State private var thumbnail: NSImage?
    @State private var hovering = false

    private var isImage: Bool { ShareUploader.canShare(url) }
    private var isShared: Bool { state.shareLinks[url.path] != nil }
    private var isUploading: Bool { state.sharing.contains(url.path) }

    var body: some View {
        ZStack {
            Color.primary.opacity(0.08)
            if let thumbnail = thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 84, height: 58)
            } else if !isImage {
                Image(systemName: "film").font(.title2).foregroundStyle(.secondary)
            }

            if hovering {
                Color.black.opacity(0.5)
                HStack(spacing: 8) {
                    action("doc.on.doc", "Copy") { coordinator.copyCapture(url) }
                    if isImage {
                        action("link", isShared ? "Copy link" : "Share link") {
                            coordinator.shareCapture(url)
                        }
                    }
                    action("folder", "Show in Finder") { coordinator.revealCapture(url) }
                }
            }

            if isUploading {
                Color.black.opacity(0.5)
                ProgressView().controlSize(.small)
            } else if isShared && !hovering {
                Image(systemName: "link.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.white, .blue)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(3)
            }
        }
        .frame(width: 84, height: 58)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { coordinator.copyCapture(url) }
        .help(url.lastPathComponent)
        .contextMenu {
            Button("Open") { coordinator.openCapture(url) }
            Button("Copy") { coordinator.copyCapture(url) }
            Button("Copy Path") { coordinator.copyPath(url) }
            Button("Save to Documents") { coordinator.saveCopy(url, to: .documentDirectory) }
            Button("Save to Downloads") { coordinator.saveCopy(url, to: .downloadsDirectory) }
            if isImage {
                Button(isShared ? "Copy Share Link" : "Share Link") { coordinator.shareCapture(url) }
            }
            Button("Show in Finder") { coordinator.revealCapture(url) }
            Divider()
            Button("Move to Trash") { coordinator.trashCapture(url) }
        }
        .task(id: url) {
            guard isImage else { return }
            thumbnail = ThumbnailCache.shared.cached(for: url)
            if thumbnail == nil {
                thumbnail = await ThumbnailCache.shared.thumbnail(for: url)
            }
        }
    }

    private func action(_ symbol: String, _ tip: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.white.opacity(0.22), in: Circle())
        }
        .buttonStyle(.plain)
        .help(tip)
    }
}
