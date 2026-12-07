import AppKit

/// Shows the fresh screenshot exactly where it was taken, with a small toolbox
/// next to it. The screenshot is already saved and on the clipboard before this
/// appears; every drawing change re-saves and re-copies it.
///
/// Closes on Esc, Return, the ✓ button, or a click anywhere outside.
final class AnnotationController: NSObject, NSWindowDelegate {
    /// New image (with drawings baked in) after each change.
    var onImageChanged: ((NSImage) -> Void)?
    var onClosed: (() -> Void)?
    /// Share button: the editor closes first (so the file is final), then this runs.
    var onShare: (() -> Void)?

    private var window: OverlayWindow?
    private var canvas: AnnotationCanvasView?
    private var toolButtons: [NSButton] = []
    private var colorButtons: [NSButton] = []
    private var outsideClickMonitor: Any?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var baseImage: CGImage?
    private var pointSize = NSSize.zero
    private var closed = false

    private let colors: [NSColor] = [.systemRed, .systemYellow, .systemGreen,
                                     .systemBlue, .black, .white]
    private let tools: [(AnnotationTool, String, String)] = [
        (.pen, "pencil", "Pen"),
        (.arrow, "arrow.up.right", "Arrow"),
        (.rect, "rectangle", "Rectangle"),
        (.text, "textformat", "Text")
    ]

    /// `rect` is in points, top-left origin, relative to `screen` (same as the
    /// selection overlay reports it).
    func show(image: NSImage, screen: NSScreen, rect: NSRect) {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        baseImage = cg
        pointSize = rect.size

        let sf = screen.frame
        let imageRect = NSRect(x: sf.minX + rect.minX, y: sf.maxY - rect.maxY,
                               width: rect.width, height: rect.height)

        let toolbar = makeToolbar()
        let gap: CGFloat = 6
        var origin = NSPoint(x: imageRect.minX, y: imageRect.minY - gap - toolbar.frame.height)
        if origin.y < sf.minY {
            // No room below: try above, else sit inside the bottom edge.
            origin.y = imageRect.maxY + gap
            if origin.y + toolbar.frame.height > sf.maxY {
                origin.y = imageRect.minY + gap
            }
        }
        origin.x = max(sf.minX, min(origin.x, sf.maxX - toolbar.frame.width))
        let toolbarRect = NSRect(origin: origin, size: toolbar.frame.size)
        let frame = imageRect.union(toolbarRect)

        let window = OverlayWindow(contentRect: frame, styleMask: .borderless,
                                   backing: .buffered, defer: false)
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovable = false
        window.isReleasedWhenClosed = false
        // Stays on the Space where the screenshot was taken. It must never
        // follow the user to another Space or app: it shows a frozen picture.
        window.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        window.delegate = self

        let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
        let canvas = AnnotationCanvasView(
            frame: imageRect.offsetBy(dx: -frame.minX, dy: -frame.minY), image: image)
        canvas.onChange = { [weak self] in self?.publish() }
        canvas.onClose = { [weak self] in self?.close(returnFocus: true) }
        toolbar.frame = toolbarRect.offsetBy(dx: -frame.minX, dy: -frame.minY)
        content.addSubview(canvas)
        content.addSubview(toolbar)
        window.contentView = content

        self.window = window
        self.canvas = canvas
        selectTool(.pen)
        selectColor(index: 0)

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)

        // Backup for "click outside": covers the case where the window never
        // became key, so windowDidResignKey would not fire.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.close(returnFocus: false)
        }

        // Close the moment the user leaves: other app, other Space, app switch.
        // Otherwise the frozen picture stays on top until the next click.
        let closeNow: (Notification) -> Void = { [weak self] _ in
            self?.close(returnFocus: false)
        }
        let appCenter = NotificationCenter.default
        observers.append((appCenter, appCenter.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil,
            queue: .main, using: closeNow)))
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        observers.append((workspaceCenter, workspaceCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil,
            queue: .main, using: closeNow)))
        observers.append((workspaceCenter, workspaceCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil,
            queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                self?.close(returnFocus: false)
            }
        }))
    }

    func close(returnFocus: Bool = false) {
        guard !closed else { return }
        closed = true
        canvas?.commitText()   // keep text that was still being typed
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        window?.delegate = nil
        window?.orderOut(nil)
        window = nil
        canvas = nil
        if returnFocus {
            // Hand focus back to the app the user was in, so ⌘V works at once.
            NSApp.deactivate()
        }
        onClosed?()
    }

    func windowDidResignKey(_ notification: Notification) {
        close(returnFocus: false)
    }

    private func publish() {
        guard let base = baseImage, let canvas = canvas,
              let image = AnnotationRenderer.render(base: base, pointSize: pointSize,
                                                    annotations: canvas.annotations) else { return }
        onImageChanged?(image)
    }

    // MARK: - Toolbar

    private func makeToolbar() -> NSView {
        var views: [NSView] = []

        for (tool, symbol, tip) in tools {
            let button = makeButton(image: symbolImage(symbol, tip), tip: tip,
                                    action: #selector(toolClicked(_:)))
            button.tag = tool.rawValue
            toolButtons.append(button)
            views.append(button)
        }
        views.append(makeSeparator())

        for (index, color) in colors.enumerated() {
            let button = makeButton(image: swatch(color), tip: "Color",
                                    action: #selector(colorClicked(_:)))
            button.tag = index
            colorButtons.append(button)
            views.append(button)
        }
        views.append(makeSeparator())

        views.append(makeButton(image: symbolImage("arrow.uturn.backward", "Undo"),
                                tip: "Undo (⌘Z)", action: #selector(undoClicked)))
        views.append(makeButton(image: symbolImage("link", "Share link"),
                                tip: "Copy public link", action: #selector(shareClicked)))
        views.append(makeButton(image: symbolImage("checkmark", "Done"),
                                tip: "Done (Return)", action: #selector(doneClicked)))

        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        let size = stack.fittingSize
        stack.frame = NSRect(origin: .zero, size: size)

        let box = NSView(frame: NSRect(origin: .zero, size: size))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor(calibratedWhite: 0.13, alpha: 0.96).cgColor
        box.layer?.cornerRadius = 8
        box.layer?.borderWidth = 1
        box.layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.15).cgColor
        box.addSubview(stack)
        return box
    }

    private func makeButton(image: NSImage, tip: String, action: Selector) -> NSButton {
        let button = NSButton(image: image, target: self, action: action)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = .white
        button.toolTip = tip
        button.refusesFirstResponder = true
        button.wantsLayer = true
        button.layer?.cornerRadius = 5
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return button
    }

    private func makeSeparator() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.2).cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        line.widthAnchor.constraint(equalToConstant: 1).isActive = true
        line.heightAnchor.constraint(equalToConstant: 18).isActive = true
        return line
    }

    private func symbolImage(_ name: String, _ description: String) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        return NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(config) ?? NSImage()
    }

    private func swatch(_ color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
            color.setFill()
            circle.fill()
            NSColor(calibratedWhite: 1, alpha: 0.6).setStroke()
            circle.lineWidth = 1
            circle.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }

    private func highlight(_ buttons: [NSButton], selectedTag: Int) {
        for button in buttons {
            button.layer?.backgroundColor = button.tag == selectedTag
                ? NSColor(calibratedWhite: 1, alpha: 0.28).cgColor
                : NSColor.clear.cgColor
        }
    }

    private func selectTool(_ tool: AnnotationTool) {
        if tool != .text { canvas?.commitText() }
        canvas?.tool = tool
        highlight(toolButtons, selectedTag: tool.rawValue)
    }

    private func selectColor(index: Int) {
        guard colors.indices.contains(index) else { return }
        canvas?.color = colors[index]
        highlight(colorButtons, selectedTag: index)
    }

    @objc private func toolClicked(_ sender: NSButton) {
        if let tool = AnnotationTool(rawValue: sender.tag) { selectTool(tool) }
    }

    @objc private func colorClicked(_ sender: NSButton) {
        selectColor(index: sender.tag)
    }

    @objc private func undoClicked() {
        canvas?.undoLast()
    }

    @objc private func shareClicked() {
        let share = onShare
        close(returnFocus: false)
        share?()
    }

    @objc private func doneClicked() {
        close(returnFocus: true)
    }
}
