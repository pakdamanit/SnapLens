import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    let back: () -> Void
    private enum Page: String, CaseIterable { case capture = "Capture", files = "Files", sharing = "Sharing" }
    @State private var page = Page.capture

    var body: some View {
        VStack(spacing: 13) {
            ZStack {
                Text("Settings").font(.system(size: 16, weight: .bold, design: .rounded))
                HStack {
                    Button(action: back) {
                        Label("Back", systemImage: "chevron.left")
                            .padding(.horizontal, 10).frame(height: 27)
                            .background(.primary.opacity(0.07), in: Capsule())
                    }.buttonStyle(.plain)
                    Spacer()
                }
            }
            Picker("Settings category", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(spacing: 10) {
                    switch page {
                    case .capture: capture
                    case .files: files
                    case .sharing: sharing
                    }
                }.frame(maxWidth: .infinity)
            }.id(page)
        }
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .toggleStyle(.switch).controlSize(.small).tint(.blue)
        .padding(16).frame(width: 360, height: 484)
    }

    private var capture: some View {
        Group {
            card("Capture", "camera.viewfinder", .blue) {
                setting("Show drawing tools", $state.showDrawingTools)
                setting("Show mouse cursor", $state.showCursor)
                setting("Reveal captures in Finder", $state.revealInFinder)
            }
            card("Shortcuts", "keyboard", .purple) {
                shortcut("Capture region", "⌘⇧1")
                shortcut("Start or stop recording", "⌘⇧7")
                shortcut("Start or finish scrolling", "⌘⇧9")
            }
            card("System", "gearshape.fill", .secondary) {
                setting("Launch at login", $state.launchAtLogin)
                Button("Screen Recording permissions…") { Permissions.openScreenCaptureSettings() }
                    .buttonStyle(.link)
            }
        }
    }

    private var files: some View {
        Group {
            card("Save location", "folder.fill", .blue) {
                Text(state.saveFolder.path).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.secondary).help(state.saveFolder.path)
                HStack {
                    Button("Choose folder…") { chooseFolder() }
                    Button("Open in Finder") { NSWorkspace.shared.open(state.saveFolder) }
                }
            }
            card("Clipboard", "doc.on.clipboard.fill", .indigo) {
                setting("Copy image", $state.copyImageToClipboard)
                setting("Copy file reference", $state.copyFileToClipboard)
            }
            card("Cleanup", "trash.fill", .orange) {
                Picker("Move to Trash", selection: $state.autoDeleteDays) {
                    Text("Never").tag(0)
                    ForEach([1, 7, 30, 90], id: \.self) { days in
                        Text(days == 1 ? "After 1 day" : "After \(days) days").tag(days)
                    }
                }
                Text("Only SnapLens captures in the save folder are affected.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var sharing: some View {
        Group {
            card("Public links", "link", .blue) {
                Text("Share uploads your image to a public host. Auto may send it to multiple hosts.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Picker("Upload to", selection: $state.shareProvider) {
                    Text("Auto (fastest)").tag("auto")
                    ForEach(ShareUploader.providers, id: \.id) { Text($0.name).tag($0.id) }
                }
                if state.shareProvider != "auto" {
                    setting("Try other hosts if upload fails", $state.shareFallback)
                }
                SecureField("ImgBB API key (optional)", text: $state.imgbbKey)
            }
            card("Upload proxy", "network", .teal) {
                Picker("Connection", selection: $state.proxyMode) {
                    Text("System setting").tag("system")
                    Text("No proxy").tag("none")
                    Text("Custom").tag("custom")
                }
                if state.proxyMode == "custom" {
                    Picker("Type", selection: $state.proxyType) {
                        Text("HTTP").tag("http")
                        Text("SOCKS5").tag("socks")
                    }
                    HStack {
                        TextField("Host", text: $state.proxyHost)
                        TextField("Port", text: $state.proxyPort).frame(width: 65)
                    }
                }
            }
        }
    }

    private func card<Content: View>(_ title: String, _ symbol: String, _ color: Color,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(color)
                    .frame(width: 25, height: 25).background(color.opacity(0.14), in: Circle())
                Text(title).font(.system(size: 13, weight: .bold, design: .rounded))
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
    }

    private func setting(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) { HStack { Text(title); Spacer() } }
    }

    private func shortcut(_ title: String, _ keys: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(keys).monospacedDigit().padding(.horizontal, 7).padding(.vertical, 2)
                .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = state.saveFolder
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            state.saveFolder = url
        }
    }
}
