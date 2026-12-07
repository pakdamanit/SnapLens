import AppKit

enum AnnotationTool: Int {
    case pen, arrow, rect, text
}

struct Annotation {
    enum Shape {
        case pen([NSPoint])
        case arrow(NSPoint, NSPoint)
        case rect(NSRect)
        case text(String, NSPoint)
    }
    var shape: Shape
    var color: NSColor
}

/// Draws annotations. Used both on screen (canvas) and when baking them into
/// the final image, so what you see is exactly what gets saved.
enum AnnotationRenderer {
    static let lineWidth: CGFloat = 3
    // Created once. Never build fonts inside draw code (see SelectionOverlayView).
    static let font = NSFont.systemFont(ofSize: 18, weight: .semibold)

    /// Expects a flipped (top-left origin) current graphics context, in points.
    static func draw(_ annotation: Annotation) {
        annotation.color.setStroke()
        annotation.color.setFill()

        switch annotation.shape {
        case .pen(let points):
            guard let first = points.first else { return }
            let path = NSBezierPath()
            path.lineWidth = lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: first)
            for p in points.dropFirst() { path.line(to: p) }
            path.stroke()

        case .arrow(let from, let to):
            let dx = to.x - from.x, dy = to.y - from.y
            let length = hypot(dx, dy)
            guard length > 0.5 else { return }
            let ux = dx / length, uy = dy / length
            let head = min(16, length * 0.6)
            let halfWidth = head * 0.5
            let neck = NSPoint(x: to.x - ux * head, y: to.y - uy * head)

            let shaft = NSBezierPath()
            shaft.lineWidth = lineWidth
            shaft.lineCapStyle = .round
            shaft.move(to: from)
            shaft.line(to: neck)
            shaft.stroke()

            let tip = NSBezierPath()
            tip.move(to: to)
            tip.line(to: NSPoint(x: neck.x - uy * halfWidth, y: neck.y + ux * halfWidth))
            tip.line(to: NSPoint(x: neck.x + uy * halfWidth, y: neck.y - ux * halfWidth))
            tip.close()
            tip.fill()

        case .rect(let rect):
            let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
            path.lineWidth = lineWidth
            path.stroke()

        case .text(let string, let origin):
            (string as NSString).draw(at: origin, withAttributes: [
                .font: font,
                .foregroundColor: annotation.color
            ])
        }
    }

    /// Bakes annotations into the screenshot at full pixel resolution.
    static func render(base: CGImage, pointSize: NSSize, annotations: [Annotation]) -> NSImage? {
        let w = base.width, h = base.height
        guard w > 0, h > 0, pointSize.width > 0, pointSize.height > 0 else { return nil }

        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: base.colorSpace ?? srgb, bitmapInfo: info)
            ?? CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                         space: srgb, bitmapInfo: info)
        guard let ctx = ctx else { return nil }

        ctx.interpolationQuality = .none
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: w, height: h))

        // Switch to top-left origin, in points, to match the canvas.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: CGFloat(w) / pointSize.width, y: -CGFloat(h) / pointSize.height)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        annotations.forEach(draw)
        NSGraphicsContext.restoreGraphicsState()

        guard let out = ctx.makeImage() else { return nil }
        return NSImage(cgImage: out, size: pointSize)
    }
}

/// Shows the captured image and lets the user draw on top of it.
final class AnnotationCanvasView: NSView, NSTextFieldDelegate {
    var tool: AnnotationTool = .pen
    var color: NSColor = .systemRed {
        didSet { editor?.textColor = color }
    }
    /// Called after every finished change (new shape, undo).
    var onChange: (() -> Void)?
    /// Called when the user asks to finish (Esc / Return).
    var onClose: (() -> Void)?

    private(set) var annotations: [Annotation] = []
    private let image: NSImage
    private var draft: Annotation?
    private var dragStart = NSPoint.zero
    private var editor: NSTextField?

    init(frame: NSRect, image: NSImage) {
        self.image = image
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds, from: .zero, operation: .copy, fraction: 1,
                   respectFlipped: true,
                   hints: [.interpolation: NSNumber(value: NSImageInterpolation.none.rawValue)])
        annotations.forEach(AnnotationRenderer.draw)
        if let draft = draft { AnnotationRenderer.draw(draft) }

        // Thin frame so it is clear the screenshot is in edit mode. Not saved.
        NSColor.controlAccentColor.setStroke()
        let frame = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        frame.lineWidth = 1
        frame.stroke()
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if editor != nil {
            commitText()
            if tool != .text { return }
        }
        dragStart = p
        switch tool {
        case .pen:
            draft = Annotation(shape: .pen([p]), color: color)
        case .arrow:
            draft = Annotation(shape: .arrow(p, p), color: color)
        case .rect:
            draft = Annotation(shape: .rect(NSRect(origin: p, size: .zero)), color: color)
        case .text:
            beginText(at: p)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard var d = draft else { return }
        let p = convert(event.locationInWindow, from: nil)
        switch d.shape {
        case .pen(var points):
            points.append(p)
            d.shape = .pen(points)
        case .arrow(let from, _):
            d.shape = .arrow(from, p)
        case .rect:
            d.shape = .rect(NSRect(x: min(dragStart.x, p.x), y: min(dragStart.y, p.y),
                                   width: abs(p.x - dragStart.x), height: abs(p.y - dragStart.y)))
        case .text:
            break
        }
        draft = d
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let d = draft else { return }
        draft = nil
        needsDisplay = true

        // Ignore plain clicks, so a stray click never marks the screenshot.
        let keep: Bool
        switch d.shape {
        case .pen(let points): keep = points.count > 2
        case .arrow(let a, let b): keep = hypot(b.x - a.x, b.y - a.y) >= 6
        case .rect(let r): keep = r.width >= 4 && r.height >= 4
        case .text: keep = false
        }
        guard keep else { return }
        annotations.append(d)
        onChange?()
    }

    // MARK: - Keys

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53, 36, 76: // Esc, Return, Enter
            onClose?()
        default:
            if event.modifierFlags.contains(.command),
               event.charactersIgnoringModifiers?.lowercased() == "z" {
                undoLast()
            } else {
                super.keyDown(with: event)
            }
        }
    }

    @objc func undo(_ sender: Any?) { undoLast() }

    func undoLast() {
        if editor != nil {
            discardText()
            return
        }
        guard !annotations.isEmpty else { return }
        annotations.removeLast()
        needsDisplay = true
        onChange?()
    }

    // MARK: - Text

    private func beginText(at p: NSPoint) {
        let height: CGFloat = 26
        let field = NSTextField(frame: NSRect(x: p.x, y: p.y - height / 2,
                                              width: max(bounds.width - p.x, 120), height: height))
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = AnnotationRenderer.font
        field.textColor = color
        field.alignment = .left
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.placeholderString = "Type, then Enter"
        field.delegate = self
        addSubview(field)
        editor = field
        window?.makeFirstResponder(field)
    }

    /// Turns the text being typed into a saved annotation.
    func commitText() {
        guard let field = editor else { return }
        editor = nil
        let string = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // NSTextField pads its text 2pt from the left edge.
        let origin = NSPoint(x: field.frame.minX + 2, y: field.frame.minY)
        let textColor = field.textColor ?? color
        field.delegate = nil
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        needsDisplay = true
        guard !string.isEmpty else { return }
        annotations.append(Annotation(shape: .text(string, origin), color: textColor))
        onChange?()
    }

    private func discardText() {
        guard let field = editor else { return }
        editor = nil
        field.delegate = nil
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        commitText()
    }

    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            discardText()
            return true
        }
        return false
    }
}
