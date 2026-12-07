import AppKit
import CoreGraphics

extension NSScreen {
    /// The CoreGraphics display ID for this screen.
    var displayID: CGDirectDisplayID? {
        let key = NSDeviceDescriptionKey(rawValue: "NSScreenNumber")
        guard let number = deviceDescription[key] as? NSNumber else { return nil }
        return CGDirectDisplayID(truncating: number)
    }
}
