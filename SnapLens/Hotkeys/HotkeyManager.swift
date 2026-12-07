import AppKit
import Carbon.HIToolbox

final class HotkeyManager {
    static let shared = HotkeyManager()

    enum ActionID: UInt32 { case screenshot = 1, recordToggle = 2, scrollToggle = 3 }

    private var eventHandler: EventHandlerRef?
    private var screenshotRef: EventHotKeyRef?
    private var recordRef: EventHotKeyRef?
    private var scrollRef: EventHotKeyRef?
    private var onScreenshot: (() -> Void)?
    private var onRecordToggle: (() -> Void)?
    private var onScrollToggle: (() -> Void)?

    // "SNLS"
    private let signature: OSType = {
        let c: [UInt8] = [0x53, 0x4E, 0x4C, 0x53]
        return (OSType(c[0]) << 24) | (OSType(c[1]) << 16) | (OSType(c[2]) << 8) | OSType(c[3])
    }()

    func register(screenshot: @escaping () -> Void, recordToggle: @escaping () -> Void,
                  scrollToggle: @escaping () -> Void) {
        guard eventHandler == nil else { return }
        onScreenshot = screenshot
        onRecordToggle = recordToggle
        onScrollToggle = scrollToggle

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        InstallEventHandler(GetApplicationEventTarget(),
                            hotkeyEventHandler,
                            1,
                            &spec,
                            selfPtr,
                            &eventHandler)

        let modifiers = UInt32(cmdKey | shiftKey)

        let shotID = EventHotKeyID(signature: signature, id: ActionID.screenshot.rawValue)
        RegisterEventHotKey(UInt32(kVK_ANSI_1), modifiers, shotID,
                            GetApplicationEventTarget(), 0, &screenshotRef)

        let recID = EventHotKeyID(signature: signature, id: ActionID.recordToggle.rawValue)
        RegisterEventHotKey(UInt32(kVK_ANSI_2), modifiers, recID,
                            GetApplicationEventTarget(), 0, &recordRef)

        let scrollID = EventHotKeyID(signature: signature, id: ActionID.scrollToggle.rawValue)
        RegisterEventHotKey(UInt32(kVK_ANSI_9), modifiers, scrollID,
                            GetApplicationEventTarget(), 0, &scrollRef)
    }

    fileprivate func fire(_ id: ActionID) {
        switch id {
        case .screenshot: onScreenshot?()
        case .recordToggle: onRecordToggle?()
        case .scrollToggle: onScrollToggle?()
        }
    }
}

private func hotkeyEventHandler(_ nextHandler: EventHandlerCallRef?,
                                _ event: EventRef?,
                                _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event = event, let userData = userData else { return noErr }
    let me = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()

    var hotID = EventHotKeyID()
    let result = GetEventParameter(event,
                                   EventParamName(kEventParamDirectObject),
                                   EventParamType(typeEventHotKeyID),
                                   nil,
                                   MemoryLayout<EventHotKeyID>.size,
                                   nil,
                                   &hotID)
    guard result == noErr, let id = HotkeyManager.ActionID(rawValue: hotID.id) else { return noErr }

    Timing.hotkeyPressed("\(id)")
    // Carbon delivers hotkeys on the main thread, so run the action right away.
    if Thread.isMainThread {
        me.fire(id)
    } else {
        DispatchQueue.main.async { me.fire(id) }
    }
    return noErr
}
