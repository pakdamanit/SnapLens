import Foundation
import os

/// Small timing log, to measure the time from hotkey press to overlay on screen.
/// Read with:  log show --last 10m --predicate 'subsystem == "com.hamed.SnapLens"'
enum Timing {
    static let log = Logger(subsystem: "com.hamed.SnapLens", category: "timing")
    private static var hotkeyAt: UInt64 = 0

    /// Call the moment the hotkey arrives.
    static func hotkeyPressed(_ name: String) {
        hotkeyAt = DispatchTime.now().uptimeNanoseconds
        log.notice("hotkey \(name, privacy: .public)")
    }

    /// Logs milliseconds since the last hotkey press.
    static func mark(_ step: String) {
        guard hotkeyAt != 0 else { return }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - hotkeyAt) / 1_000_000
        log.notice("\(step, privacy: .public) +\(ms, format: .fixed(precision: 1), privacy: .public) ms")
    }
}
