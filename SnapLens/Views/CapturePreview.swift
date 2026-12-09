import AppKit
import QuartzCore

/// Small floating preview in the bottom-right corner after a capture, like
/// macOS's ⌘⇧4 thumbnail.
/// - Drag it into any app (Mail, Slack, Finder…) to drop the file.
/// - Click it to open the file.
/// - It hides by itself after a few seconds (not while the mouse is over it).
/// - `update` swaps in a new image and flashes "Copied to clipboard" so the
///   user sees the clipboard now holds the edited image.
final class CapturePreview {
    private static var current: CapturePreview?

    private let panel: NSPanel
    private let view: PreviewView
    private var hideWork: DispatchWorkItem?
    private static let visibleSeconds: TimeInterval = 6

    static func show(image: NSImage, url: URL, copied: Bool, screen: NSScreen?) {
        let preview = current ?? CapturePreview()
        current = preview
        preview.view.url = url
        preview.view.setImage(image)
        preview.place(on: screen ?? NSScreen.main)
        preview.panel.orderFrontRegardless()
        preview.view.flash(copied: copied)
        preview.scheduleHide()
    }

    /// New image for the same file (after drawing). Brings the preview back if
    /// it already hid.
    static func update(image: NSImage, url: URL, copied: Bool) {
        guard let preview = current, preview.view.url == url else {
            show(image: image, url: url, copied: copied, screen: nil)
            return
        }
        preview.view.setImage(image)
        preview.panel.orderFrontRegardless()
        preview.view.flash(copied: copied, refreshed: true)
        preview.scheduleHide()
    }

    static func hide() {
        current?.close()
    }

    private init() {
        view = PreviewView(frame: NSRect(x: 0, y: 0, width: PreviewView.size.width,
                                         height: PreviewView.size.height))
        panel = NSPanel(contentRect: view.frame,
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = view

        view.onClick = { [weak self] in
            guard let url = self?.view.url else { return }
            NSWorkspace.shared.open(url)
            self?.close()
        }
        view.onDragEnded = { [weak self] in self?.close() }
        view.onHoverChanged = { [weak self] hovering in
            if hovering { self?.hideWork?.cancel() } else { self?.scheduleHide() }
        }
    }

    private func place(on screen: NSScreen?) {
        guard let area = screen?.visibleFrame else { return }
        let margin: CGFloat = 20
        panel.setFrameOrigin(NSPoint(x: area.maxX - panel.frame.width - margin,
                                     y: area.minY + margin))
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.view.isHovering else { return }
            self.close()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.visibleSeconds, execute: work)
    }

    private func close() {
        hideWork?.cancel()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            self.panel.orderOut(nil)
            self.panel.alphaValue = 1
            if CapturePreview.current === self { CapturePreview.current = nil }
        })
    }
}

/// Thumbnail + "Copied to clipboard" badge. Acts as a drag source for the file.
/// The picture is drawn with plain CALayers (not NSImageView) so the refresh
/// bounce can scale from its center.
private final class PreviewView: NSView, NSDraggingSource {
    static let size = NSSize(width: 220, height: 170)

    var url: URL?
    var onClick: (() -> Void)?
    var onDragEnded: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    private(set) var isHovering = false

    private var image: NSImage?
    private let imageLayer = CALayer()     // the picture
    private let flashLayer = CALayer()     // white flash on top of it
    private let badge = NSTextField(labelWithString: "")
    private let badgeBox = NSView()
    private var mouseDownPoint: NSPoint?

    private static let restBorder = NSColor.white.withAlphaComponent(0.5).cgColor
    private static let glow = NSColor.systemGreen.cgColor

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false

        imageLayer.cornerRadius = 8
        imageLayer.masksToBounds = true
        imageLayer.borderWidth = 1
        imageLayer.borderColor = Self.restBorder
        imageLayer.backgroundColor = NSColor.black.withAlphaComponent(0.25).cgColor
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer?.addSublayer(imageLayer)

        flashLayer.backgroundColor = NSColor.white.cgColor
        flashLayer.opacity = 0
        imageLayer.addSublayer(flashLayer)

        badgeBox.wantsLayer = true
        badgeBox.layer?.cornerRadius = 11
        badge.font = .systemFont(ofSize: 12, weight: .semibold)
        badge.textColor = .white
        badge.alignment = .center
        badgeBox.addSubview(badge)
        addSubview(badgeBox)

        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // All clicks/drags come here, not to the subviews.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    func setImage(_ image: NSImage) {
        self.image = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image.layerContents(forContentsScale: window?.backingScaleFactor ?? 2)
        CATransaction.commit()
        needsLayout = true
    }

    private var imageFrame = NSRect.zero

    override func layout() {
        super.layout()
        let badgeHeight: CGFloat = 22
        let gap: CGFloat = 8
        // Picture fits the space above the badge, keeping its aspect ratio,
        // pinned to the bottom-right so it hugs the screen corner.
        let maxW = bounds.width - 8              // room for the bounce
        let maxH = bounds.height - badgeHeight - gap - 8
        var w = maxW, h = maxH
        if let size = image?.size, size.width > 0, size.height > 0 {
            let s = min(maxW / size.width, maxH / size.height, 1)
            w = max(size.width * s, 60)
            h = max(size.height * s, 40)
        }
        imageFrame = NSRect(x: bounds.width - w - 4, y: badgeHeight + gap, width: w, height: h)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.bounds = CGRect(origin: .zero, size: imageFrame.size)
        imageLayer.position = CGPoint(x: imageFrame.midX, y: imageFrame.midY)
        flashLayer.frame = imageLayer.bounds
        CATransaction.commit()

        badge.sizeToFit()
        let bw = badge.frame.width + 20
        badgeBox.frame = NSRect(x: bounds.width - bw - 4, y: 0, width: bw, height: badgeHeight)
        badge.frame = NSRect(x: 10, y: (badgeHeight - badge.frame.height) / 2,
                             width: badge.frame.width, height: badge.frame.height)
    }

    /// First show: soft flash. Refresh (after drawing): bounce + bright white
    /// flash + green glow + "Clipboard updated", so the change is clear.
    func flash(copied: Bool, refreshed: Bool = false) {
        let text: String
        if !copied { text = refreshed ? "✓ Saved again" : "✓ Saved" }
        else { text = refreshed ? "✓ Clipboard updated" : "✓ Copied to clipboard" }
        badge.stringValue = text
        badgeBox.layer?.backgroundColor = (copied ? NSColor.systemGreen : NSColor.systemBlue).cgColor
        needsLayout = true
        layoutSubtreeIfNeeded()

        // White flash over the picture.
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = refreshed ? 0.9 : 0.6
        fade.toValue = 0
        fade.duration = refreshed ? 0.6 : 0.4
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        flashLayer.add(fade, forKey: "flash")

        // Badge pops in.
        if let badgeLayer = badgeBox.layer {
            let pop = CAKeyframeAnimation(keyPath: "opacity")
            pop.values = [0, 1, 0.5, 1]
            pop.keyTimes = [0, 0.25, 0.55, 1]
            pop.duration = 0.6
            badgeLayer.add(pop, forKey: "pop")
        }

        guard refreshed else { return }

        // Bounce: quick grow, spring back.
        let bounce = CASpringAnimation(keyPath: "transform.scale")
        bounce.fromValue = 1.08
        bounce.toValue = 1.0
        bounce.damping = 9
        bounce.stiffness = 220
        bounce.initialVelocity = 4
        bounce.duration = bounce.settlingDuration
        imageLayer.add(bounce, forKey: "bounce")

        // Green glow border that fades back to the normal thin border.
        let color = CABasicAnimation(keyPath: "borderColor")
        color.fromValue = Self.glow
        color.toValue = Self.restBorder
        let width = CABasicAnimation(keyPath: "borderWidth")
        width.fromValue = 4
        width.toValue = 1
        let glow = CAAnimationGroup()
        glow.animations = [color, width]
        glow.duration = 0.9
        glow.timingFunction = CAMediaTimingFunction(name: .easeIn)
        imageLayer.add(glow, forKey: "glow")
    }

    // MARK: Hover

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        onHoverChanged?(false)
    }

    // MARK: Click / drag

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, let url = url else { return }
        let p = event.locationInWindow
        guard hypot(p.x - start.x, p.y - start.y) > 4 else { return }
        mouseDownPoint = nil

        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(imageFrame, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if mouseDownPoint != nil { onClick?() }
        mouseDownPoint = nil
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        if operation != [] { onDragEnded?() }
    }
}
