import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    let coordinator: CaptureCoordinator
    private var keepAwake: NSObjectProtocol?
    private var cleanupTimer: Timer?

    override init() {
        self.coordinator = CaptureCoordinator(state: state)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A menu bar app with no window gets "App Nap": macOS slows it down
        // while idle, so the first hotkey after a pause reacts late. Opt out.
        // (Still lets the Mac sleep normally.)
        keepAwake = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Instant response to capture hotkeys")

        HotkeyManager.shared.register(
            screenshot: { [weak coordinator] in coordinator?.startScreenshot() },
            recordToggle: { [weak coordinator] in coordinator?.toggleRecording() },
            scrollToggle: { [weak coordinator] in coordinator?.toggleScrollCapture() }
        )
        coordinator.start()

        // Remove old captures now, then once an hour (the app runs for days).
        state.cleanOldCaptures()
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak state] _ in
            state?.cleanOldCaptures()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }
}
