import SwiftUI

struct MenuView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var coordinator: CaptureCoordinator
    @State private var showingSettings = false

    var body: some View {
        if showingSettings {
            SettingsView { showingSettings = false }
        } else {
            captureMenu
        }
    }

    private var captureMenu: some View {
        VStack(spacing: 13) {
            HStack(spacing: 7) {
                Image("MenuBarLogo").renderingMode(.template).resizable()
                    .frame(width: 19, height: 19).foregroundStyle(.blue)
                Text("SnapLens").font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Button { NSWorkspace.shared.open(state.saveFolder) } label: {
                    Label("Captures", systemImage: "folder")
                        .padding(.horizontal, 10).frame(height: 27)
                        .background(.primary.opacity(0.065), in: Capsule())
                }
                .help("Open Captures Folder")
            }

            Button { closeMenuThen { coordinator.startScreenshot() } } label: {
                ZStack(alignment: .leading) {
                    CaptureLandscape()
                    VStack(alignment: .leading, spacing: 9) {
                        Image(systemName: "camera.viewfinder").font(.system(size: 24))
                        Text("Capture Region").font(.system(size: 21, weight: .bold, design: .rounded))
                        Text("⌘⇧1").padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.white.opacity(0.18), in: Capsule())
                    }.foregroundStyle(.white).padding(.leading, 17)
                }
                .frame(height: 116)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .contentShape(Rectangle())
            }
            .buttonStyle(CaptureButtonStyle())

            HStack(spacing: 9) {
                Button { closeMenuThen { coordinator.toggleScrollCapture() } } label: {
                    actionTile("Scrolling", "arrow.up.and.down.text.horizontal", "⌘⇧9", .indigo)
                }
                .help("Capture Scrolling Region")
                if state.isRecording {
                    // Stopping from the popover can interrupt recorder finalization.
                    actionTile(durationText(state.recordingDuration), "record.circle.fill", "Stop ⌘⇧7", .red)
                } else {
                    Button { closeMenuThen { coordinator.toggleRecording() } } label: {
                        actionTile("Record", "video.fill", "⌘⇧7", .pink)
                    }
                    .help("Record Region")
                }
            }.buttonStyle(CaptureButtonStyle())

            HStack {
                Text("Recent captures").font(.system(size: 13, weight: .semibold))
                Spacer()
                if let message = state.menuMessage {
                    Text(message).foregroundStyle(.tint).lineLimit(1)
                }
            }
            if state.recentCaptures.isEmpty {
                Label("Your captures will appear here", systemImage: "photo.on.rectangle")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 65)
                    .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(104), spacing: 8), count: 3), spacing: 8) {
                    ForEach(state.recentCaptures, id: \.self) { CaptureTile(url: $0) }
                }
            }

            Divider()
            HStack {
                Button { showingSettings = true } label: { Label("Settings", systemImage: "gearshape.fill") }
                Spacer()
                Button { closeMenuThen { showAbout() } } label: { Label("About", systemImage: "info.circle") }
                    .help("SnapLens v\(appVersion)")
                Spacer()
                Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power") }
                    .help("Quit SnapLens (⌘Q)")
            }.foregroundStyle(.secondary)
        }
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .buttonStyle(.plain)
        .padding(16)
        .frame(width: 360)
        .onAppear { state.refreshRecent() }
    }

    private func actionTile(_ title: String, _ symbol: String, _ keys: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color).frame(width: 32, height: 32)
                .background(color.opacity(0.13), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(keys).foregroundStyle(.secondary).font(.caption)
            }
            Spacer(minLength: 0)
        }
        .padding(11).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 13))
        .contentShape(Rectangle())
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
                    .frame(width: 104, height: 66)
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
        .frame(width: 104, height: 66)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.15)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { coordinator.copyCapture(url) }
        .help(url.lastPathComponent)
        .contextMenu {
            Button("Save to Documents") { coordinator.saveCopy(url, to: .documentDirectory) }
            Divider()
            Button("Open") { coordinator.openCapture(url) }
            Button("Copy") { coordinator.copyCapture(url) }
            Button("Copy Path") { coordinator.copyPath(url) }
            Button("Save to Downloads") { coordinator.saveCopy(url, to: .downloadsDirectory) }
            Button("Save to Pictures") { coordinator.saveCopy(url, to: .picturesDirectory) }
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

private struct CaptureButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.76 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

private struct CaptureLandscape: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let center = CGPoint(x: w - 66, y: 51)
            for radius: CGFloat in [62, 45, 28] {
                let circle = CGRect(x: center.x - radius, y: center.y - radius,
                                    width: 2 * radius, height: 2 * radius)
                context.fill(Path(ellipseIn: circle), with: .color(.white.opacity(radius == 28 ? 0.94 : 0.11)))
            }
            for (index, color) in [0x6896EF, 0x4065D3, 0x233E9F].enumerated() {
                let y = h - 23 + CGFloat(index) * 12
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: h))
                ridge.addLine(to: CGPoint(x: 0, y: y))
                ridge.addLine(to: CGPoint(x: 162, y: y - 2))
                let peak = w - CGFloat([83, 24, 115][index])
                ridge.addLine(to: CGPoint(x: peak, y: y - 40))
                ridge.addLine(to: CGPoint(x: w, y: y - 17))
                ridge.addLine(to: CGPoint(x: w, y: h))
                ridge.closeSubpath()
                context.fill(ridge, with: .color(Color(red: Double(color >> 16)/255,
                    green: Double(color >> 8 & 255)/255, blue: Double(color & 255)/255)))
            }
            for x: CGFloat in [-1, 1] {
                for y: CGFloat in [-1, 1] {
                    var corner = Path()
                    corner.move(to: CGPoint(x: center.x + 25*x, y: 58 + 38*y))
                    corner.addLine(to: CGPoint(x: center.x + 38*x, y: 58 + 38*y))
                    corner.addLine(to: CGPoint(x: center.x + 38*x, y: 58 + 25*y))
                    context.stroke(corner, with: .color(.white), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .background(LinearGradient(colors: [Color(red: 0.12, green: 0.19, blue: 0.63),
                                           Color(red: 0.22, green: 0.48, blue: 0.96), .cyan],
                                   startPoint: .leading, endPoint: .trailing))
    }
}
