import AppKit

final class SelectionOverlayView: NSView {
    var hostScreen: NSScreen?
    var onComplete: ((NSRect) -> Void)?
    var onCancel: (() -> Void)?

    private var start = NSPoint.zero
    private var current = NSPoint.zero
    private var dragging = false
    private var loggedFirstDraw = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private let dimColor = NSColor(white: 0, alpha: 0.35)
    private let borderColor = NSColor(calibratedRed: 0.23, green: 0.51, blue: 0.96, alpha: 1.0)

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NSCursor.crosshair.push()
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        current = start
        dragging = true
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        NSCursor.pop()

        let rect = selectionRect()
        if rect.width < 5 || rect.height < 5 {
            onCancel?()
            return
        }
        onComplete?(rect)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            if dragging { NSCursor.pop() }
            onCancel?()
        }
    }

    private func selectionRect() -> NSRect {
        let x = min(start.x, current.x)
        let y = min(start.y, current.y)
        let w = abs(current.x - start.x)
        let h = abs(current.y - start.y)
        // Whole points only: a half-point edge makes the capture resample and
        // look soft.
        return NSRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded())
    }

    override func draw(_ dirtyRect: NSRect) {
        if !loggedFirstDraw {
            loggedFirstDraw = true
            Timing.mark("overlay first draw")
        }
        dimColor.setFill()

        guard dragging else {
            bounds.fill()
            return
        }

        let r = selectionRect().intersection(bounds)

        // Dim everything EXCEPT the selection: fill the four rects around it.
        // (destinationOut punch-out was unreliable, so leave the hole truly
        //  empty instead.)
        let top = NSRect(x: 0, y: 0, width: bounds.width, height: r.minY)
        let bottom = NSRect(x: 0, y: r.maxY, width: bounds.width, height: bounds.height - r.maxY)
        let left = NSRect(x: 0, y: r.minY, width: r.minX, height: r.height)
        let right = NSRect(x: r.maxX, y: r.minY, width: bounds.width - r.maxX, height: r.height)
        for rect in [top, bottom, left, right] { rect.fill() }

        // Border
        borderColor.setStroke()
        let border = NSBezierPath(rect: r)
        border.lineWidth = 2
        border.stroke()

        // Size label (points)
        let scale = hostScreen?.backingScaleFactor ?? 1
        let label = String(format: "%d × %d", Int(r.width * scale), Int(r.height * scale))
        drawBadge(label, at: NSPoint(x: r.minX, y: r.minY))
    }

    // Built once and kept alive. Creating a new NSFont on every draw (many times
    // per second while dragging) let CoreText free the old font on a background
    // queue while the next draw was measuring text, which crashed with
    // "attempt to insert nil object" inside CoreText.
    private static let badgeAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
        .foregroundColor: NSColor.white
    ]

    private func drawBadge(_ text: String, at point: NSPoint) {
        let attrs = Self.badgeAttrs
        let size = (text as NSString).size(withAttributes: attrs)
        let pad: CGFloat = 5
        let origin = NSPoint(x: point.x, y: max(point.y - size.height - pad * 2, 0))
        let rect = NSRect(x: origin.x, y: origin.y, width: size.width + pad * 2, height: size.height + pad)

        NSColor(calibratedWhite: 0, alpha: 0.7).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()

        let textOrigin = NSPoint(x: origin.x + pad, y: origin.y + pad / 2)
        (text as NSString).draw(at: textOrigin, withAttributes: attrs)
    }
}
