import SwiftUI

@main
struct SnapLensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// Template logo sized for the menu bar (auto-tints for light/dark).
    private static let menuBarLogo: NSImage = {
        let img = NSImage(named: "MenuBarLogo") ?? NSImage()
        img.size = NSSize(width: 18, height: 18)
        img.isTemplate = true
        return img
    }()

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(appDelegate.state)
                .environmentObject(appDelegate.coordinator)
        } label: {
            Label {
                Text("SnapLens")
            } icon: {
                if appDelegate.state.isRecording {
                    Image(systemName: "record.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.red)
                } else {
                    Image(nsImage: Self.menuBarLogo)
                }
            }
            .labelStyle(.iconOnly)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(appDelegate.state)
                .environmentObject(appDelegate.coordinator)
        }
    }
}
