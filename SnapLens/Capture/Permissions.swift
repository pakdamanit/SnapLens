import AppKit
import CoreGraphics

enum Permissions {
    /// Triggers the system Screen Recording prompt once, if not already granted.
    /// Safe to call repeatedly.
    static func requestScreenCapture() {
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
        }
    }

    static var hasScreenCapture: Bool { CGPreflightScreenCaptureAccess() }

    /// Needed to scroll other apps for the scrolling screenshot.
    /// With `prompt`, macOS shows its "allow in Accessibility" dialog once.
    static func hasAccessibility(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    static func openScreenCaptureSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
