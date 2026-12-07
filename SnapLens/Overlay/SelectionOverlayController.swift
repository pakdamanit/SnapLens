import AppKit

protocol SelectionOverlayDelegate: AnyObject {
    func overlayDidComplete(screen: NSScreen, rect: NSRect)
    func overlayDidCancel()
}

/// Shows a full-screen overlay on every display so the user can drag a selection rectangle.
final class SelectionOverlayController {
    weak var delegate: SelectionOverlayDelegate?

    private var windows: [OverlayWindow] = []
    private var views: [SelectionOverlayView] = []
    private(set) var isShown = false

    func show() {
        guard !isShown else { return }
        isShown = true

        // Activate first so the overlay is key the moment it appears — otherwise
        // the app becomes active only after the windows are shown and the first
        // click/drag is swallowed, which feels like a delay before you can select.
        NSApp.activate(ignoringOtherApps: true)

        for screen in NSScreen.screens {
            let window = OverlayWindow(contentRect: screen.frame,
                                       styleMask: .borderless,
                                       backing: .buffered,
                                       defer: false,
                                       screen: screen)
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = false
            window.isMovable = false
            window.hidesOnDeactivate = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            window.isReleasedWhenClosed = false

            let view = SelectionOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.hostScreen = screen
            view.onComplete = { [weak self] rect in
                self?.complete(screen: screen, rect: rect)
            }
            view.onCancel = { [weak self] in
                self?.cancel()
            }

            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            view.window?.makeFirstResponder(view)

            windows.append(window)
            views.append(view)
        }
    }

    func dismiss() {
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        views.removeAll()
        isShown = false
    }

    private func complete(screen: NSScreen, rect: NSRect) {
        dismiss()
        delegate?.overlayDidComplete(screen: screen, rect: rect)
    }

    private func cancel() {
        dismiss()
        delegate?.overlayDidCancel()
    }
}
