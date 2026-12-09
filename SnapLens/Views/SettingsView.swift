import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var coordinator: CaptureCoordinator

    var body: some View {
        Form {
            Section("Save location") {
                HStack {
                    Text(state.saveFolder.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Choose…") { chooseFolder() }
                    Button("Open") { NSWorkspace.shared.open(state.saveFolder) }
                }
            }

            Section {
                Picker("Delete old captures", selection: $state.autoDeleteDays) {
                    Text("Never").tag(0)
                    Text("After 1 day").tag(1)
                    Text("After 7 days").tag(7)
                    Text("After 30 days").tag(30)
                    Text("After 90 days").tag(90)
                }
            } header: {
                Text("Cleanup")
            } footer: {
                Text("Old SnapLens screenshots and recordings in the save folder are moved to the Trash.")
            }

            Section("Clipboard") {
                Toggle("Copy image to clipboard", isOn: $state.copyImageToClipboard)
                Toggle("Copy file reference to clipboard", isOn: $state.copyFileToClipboard)
            }

            Section("Capture") {
                Toggle("Show drawing tools after a screenshot", isOn: $state.showDrawingTools)
                Toggle("Show mouse cursor", isOn: $state.showCursor)
                Toggle("Reveal file in Finder after capture", isOn: $state.revealInFinder)
            }

            Section("Share link") {
                Text("Share uploads the image to a free image host and copies a public link. Only when you click Share.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Upload to", selection: $state.shareProvider) {
                    Text("Auto (fastest working host)").tag("auto")
                    ForEach(ShareUploader.providers, id: \.id) { p in
                        Text(p.name).tag(p.id)
                    }
                }
                if state.shareProvider != "auto" {
                    Toggle("If it fails, try other hosts", isOn: $state.shareFallback)
                }
                SecureField("ImgBB API key (optional)", text: $state.imgbbKey,
                            prompt: Text("free key from api.imgbb.com"))
                Picker("Proxy for uploads", selection: $state.proxyMode) {
                    Text("System setting").tag("system")
                    Text("No proxy").tag("none")
                    Text("Custom").tag("custom")
                }
                if state.proxyMode == "custom" {
                    Picker("Type", selection: $state.proxyType) {
                        Text("HTTP").tag("http")
                        Text("SOCKS5").tag("socks")
                    }
                    TextField("Host", text: $state.proxyHost, prompt: Text("127.0.0.1"))
                    TextField("Port", text: $state.proxyPort, prompt: Text("7777"))
                }
            }

            Section("Startup") {
                Toggle("Launch SnapLens at login", isOn: $state.launchAtLogin)
            }

            Section("Global shortcuts") {
                row("Capture region", shortcut: "⌘⇧1")
                row("Record / stop recording", shortcut: "⌘⇧2")
                row("Scrolling capture / finish", shortcut: "⌘⇧9")
            }

            Section {
                Button("Open Screen Recording settings…") {
                    Permissions.openScreenCaptureSettings()
                }
            }
        }
        .formStyle(.grouped)
        .scenePadding()
        .frame(width: 460, height: 720)
    }

    private func row(_ title: String, shortcut: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(shortcut)
                .font(.body.monospaced())
                .foregroundStyle(.secondary)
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
