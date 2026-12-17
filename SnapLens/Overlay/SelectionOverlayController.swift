import AppKit

protocol SelectionOverlayDelegate: AnyObject {
    func overlayDidComplete(screen: NSScreen, rect: NSRect)
    /// Window mode pick. `rect` is the window frame in points, top-left origin,
    /// relative to `screen` (the screen holding most of the window).
    func overlayDidPickWindow(id: CGWindowID, screen: NSScreen, rect: NSRect)
    func overlayDidCancel()
}

/// Shows a full-screen overlay on every display so the user can drag a selection rectangle.
final class SelectionOverlayController {
    weak var delegate: SelectionOverlayDelegate?

    private var windows: [OverlayWindow] = []
    private var views: [SelectionOverlayView] = []
    private(set) var isShown = false

    // Window mode (Space, like ⌘⇧4 then Space): hover highlights a window,
    // click picks it.
    private var windowMode = false
    private var pickable: [PickableWindow] = []
    private var hovered: PickableWindow?

    var frozenFrames: [CGDirectDisplayID: ScreenshotCapture.FrozenFrame] = [:]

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
            window.acceptsMouseMovedEvents = true

            let view = SelectionOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.hostScreen = screen
            if let id = screen.displayID, let frame = frozenFrames[id] {
                view.frozenImage = NSImage(cgImage: frame.pixels, size: frame.size)
            }
            view.onComplete = { [weak self] rect in
                self?.complete(screen: screen, rect: rect)
            }
            view.onCancel = { [weak self] in
                self?.cancel()
            }
            view.onToggleWindowMode = { [weak self] in
                self?.toggleWindowMode()
            }
            view.onMouseMoved = { [weak self] in
                self?.updateHover()
            }
            view.onPickWindow = { [weak self] in
                self?.pickHoveredWindow()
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
        pickable.removeAll()
        hovered = nil
        windowMode = false
        isShown = false
    }

    // MARK: - Window mode

    private func toggleWindowMode() {
        windowMode.toggle()
        if windowMode {
            // Read once per toggle: the windows can't move while the overlay is up.
            pickable = WindowPicker.list()
            NSCursor.arrow.set()
        } else {
            pickable.removeAll()
            NSCursor.crosshair.set()
        }
        for view in views { view.windowMode = windowMode }
        hovered = nil
        updateHover()
    }

    private func updateHover() {
        guard windowMode else { return }
        let point = WindowPicker.mouseLocation
        let hit = pickable.first { $0.frame.contains(point) }   // front-most first
        guard hit?.id != hovered?.id else { return }
        hovered = hit
        for view in views {
            guard let screen = view.hostScreen, let hit = hit else {
                view.windowHighlight = nil
                continue
            }
            let origin = screen.cgOrigin
            view.windowHighlight = hit.frame.offsetBy(dx: -origin.x, dy: -origin.y)
        }
    }

    private func pickHoveredWindow() {
        guard let window = hovered, let screen = bestScreen(for: window.frame) else { return }
        let origin = screen.cgOrigin
        let rect = window.frame.offsetBy(dx: -origin.x, dy: -origin.y)
        dismiss()
        delegate?.overlayDidPickWindow(id: window.id, screen: screen, rect: rect)
    }

    /// Screen that shows the biggest part of the window.
    private func bestScreen(for frame: CGRect) -> NSScreen? {
        NSScreen.screens.max { a, b in
            area(frame, on: a) < area(frame, on: b)
        }
    }

    private func area(_ frame: CGRect, on screen: NSScreen) -> CGFloat {
        guard let id = screen.displayID else { return 0 }
        let r = frame.intersection(CGDisplayBounds(id))
        return r.isNull ? 0 : r.width * r.height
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
