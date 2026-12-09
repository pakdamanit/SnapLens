import AppKit
import CoreGraphics

/// A normal app window that can be picked in window mode.
/// `frame` is in global CoreGraphics coordinates (top-left origin of the main display).
struct PickableWindow {
    let id: CGWindowID
    let frame: CGRect
}

enum WindowPicker {
    /// On-screen app windows, front to back. Skips our own windows, menu bar,
    /// Dock and other system layers.
    static func list() -> [PickableWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return info.compactMap { entry in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  (entry[kCGWindowOwnerPID as String] as? pid_t) != ownPID,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let number = entry[kCGWindowNumber as String] as? UInt32,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 40, bounds.height >= 40 else { return nil }
            return PickableWindow(id: CGWindowID(number), frame: bounds)
        }
    }

    /// Current mouse position in global CoreGraphics coordinates.
    static var mouseLocation: CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }
}

extension NSScreen {
    /// Top-left corner of this screen in global CoreGraphics coordinates.
    var cgOrigin: CGPoint {
        guard let id = displayID else { return .zero }
        return CGDisplayBounds(id).origin
    }
}
