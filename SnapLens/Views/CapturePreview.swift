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
    /// Same actions as the Recent captures grid in the menu. Set once by the
    /// coordinator.
    struct Actions {
        var open: (URL) -> Void
        var copy: (URL) -> Void
        var copyPath: (URL) -> Void
        var saveTo: (URL, FileManager.SearchPathDirectory) -> Bool
        var share: (URL) -> Void
        var reveal: (URL) -> Void
        var trash: (URL) -> Void
    }
    static var actions: Actions?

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
        preview.view.setHovering(preview.panel.frame.contains(NSEvent.mouseLocation))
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
        preview.view.setHovering(preview.panel.frame.contains(NSEvent.mouseLocation))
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
        view.onAction = { [weak self] kind in
            guard let self = self, let url = self.view.url, let actions = Self.actions else { return }
            switch kind {
            case .open:
                actions.open(url)
                self.close()
            case .copy:
                actions.copy(url)
                self.view.flash(copied: true, refreshed: true)
                self.scheduleHide()
            case .copyPath:
                actions.copyPath(url)
                self.view.flash(copied: true, refreshed: true, message: "✓ Path copied")
                self.scheduleHide()
            case .save(let directory):
                _ = actions.saveTo(url, directory)
                self.close()
            case .share:
                actions.share(url)
            case .reveal:
                actions.reveal(url)
                self.close()
            case .trash:
                actions.trash(url)
                self.close()
            }
        }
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
            guard let self = self else { return }
            // Tracking events can be missed when the panel appears under the pointer.
            if self.panel.frame.contains(NSEvent.mouseLocation) {
                self.view.setHovering(true)
                self.scheduleHide()
                return
            }
            self.close(automatic: true)
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.visibleSeconds, execute: work)
    }

    private func close(automatic: Bool = false) {
        hideWork?.cancel()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            if automatic && self.panel.frame.contains(NSEvent.mouseLocation) {
                self.panel.alphaValue = 1
                self.view.setHovering(true)
                self.scheduleHide()
                return
            }
            self.panel.orderOut(nil)
            self.panel.alphaValue = 1
            if CapturePreview.current === self { CapturePreview.current = nil }
        })
    }
}

/// Thumbnail + "Copied to clipboard" badge. Acts as a drag source for the file.
/// The picture is drawn with plain CALayers (not NSImageView) so the refresh
/// bounce can scale from its center.
enum PreviewAction { case open, copy, copyPath, save(FileManager.SearchPathDirectory), share, reveal, trash }

private final class PreviewView: NSView, NSDraggingSource {
    static let size = NSSize(width: 220, height: 170)

    var onAction: ((PreviewAction) -> Void)?
    /// Hover buttons over the picture, like the menu's Recent captures grid.
    private var actionButtons: [PreviewButton] = []
    private let buttonBarBack = NSView()

    var url: URL?
    var onClick: (() -> Void)?
    var onDragEnded: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    private var isHovering = false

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

        buttonBarBack.wantsLayer = true
        buttonBarBack.layer?.cornerRadius = 15
        buttonBarBack.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        for (symbol, tip, kind) in [("doc.on.doc", "Copy", PreviewAction.copy),
                                    ("square.and.arrow.down", "Save to Documents", .save(.documentDirectory)),
                                    ("photo", "Save to Pictures", .save(.picturesDirectory)),
                                    ("doc.on.clipboard", "Copy path", .copyPath),
                                    ("link", "Share link", .share),
                                    ("folder", "Show in Finder", .reveal),
                                    ("trash", "Move to Trash", .trash)] {
            let button = makeButton(symbol, tip, kind)
            actionButtons.append(button)
            buttonBarBack.addSubview(button)
        }
        buttonBarBack.alphaValue = 0
        addSubview(buttonBarBack)

        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError() }

    private func makeButton(_ symbol: String, _ tip: String, _ kind: PreviewAction) -> PreviewButton {
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(config)
        let button = PreviewButton(image: image ?? NSImage(), target: self,
                                   action: #selector(buttonClicked(_:)))
        button.kind = kind
        button.isBordered = false
        button.contentTintColor = .white
        button.toolTip = tip
        button.wantsLayer = true
        button.layer?.cornerRadius = 11
        button.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        return button
    }

    @objc private func buttonClicked(_ sender: PreviewButton) {
        onAction?(sender.kind)
    }

    // Right-click: same menu as a Recent capture in the menu bar.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        func item(_ title: String, _ kind: PreviewAction) {
            let i = NSMenuItem(title: title, action: #selector(menuClicked(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = kind
            menu.addItem(i)
        }
        item("Save to Documents", .save(.documentDirectory))
        menu.addItem(.separator())
        item("Open", .open)
        item("Copy", .copy)
        item("Copy Path", .copyPath)
        item("Save to Downloads", .save(.downloadsDirectory))
        item("Save to Pictures", .save(.picturesDirectory))
        item("Share Link", .share)
        item("Show in Finder", .reveal)
        menu.addItem(.separator())
        item("Move to Trash", .trash)
        return menu
    }

    @objc private func menuClicked(_ sender: NSMenuItem) {
        if let kind = sender.representedObject as? PreviewAction { onAction?(kind) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // All clicks/drags come here, not to the subviews.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        if buttonBarBack.alphaValue > 0,
           let hit = super.hitTest(point), hit is PreviewButton {
            return hit
        }
        return self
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
        // Wrap narrow previews. The aspect-fit image can use a padded frame
        // when a very small capture leaves too little room for the controls.
        let side: CGFloat = 22
        let pitch: CGFloat = side + 6
        let count = actionButtons.count
        let columns = w >= CGFloat(count) * pitch + 16 ? count : (h >= 100 && w < 128 ? 3 : 4)
        let rows = (count + columns - 1) / columns
        let barWidth = CGFloat(columns) * pitch + 4
        let barHeight = CGFloat(rows) * pitch + 2
        w = max(w, barWidth + 12)
        h = max(h, barHeight + 12)
        imageFrame = NSRect(x: bounds.width - w - 4, y: badgeHeight + gap, width: w, height: h)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.bounds = CGRect(origin: .zero, size: imageFrame.size)
        imageLayer.position = CGPoint(x: imageFrame.midX, y: imageFrame.midY)
        flashLayer.frame = imageLayer.bounds
        CATransaction.commit()

        buttonBarBack.frame = NSRect(x: imageFrame.maxX - barWidth - 6,
                                     y: imageFrame.maxY - barHeight - 6,
                                     width: barWidth, height: barHeight)
        for (index, button) in actionButtons.enumerated() {
            let row = index / columns
            let rowCount = min(columns, count - row * columns)
            let inset = (barWidth - CGFloat(rowCount) * pitch + 6) / 2
            button.frame = NSRect(x: inset + CGFloat(index % columns) * pitch,
                                  y: barHeight - 4 - side - CGFloat(row) * pitch,
                                  width: side, height: side)
        }

        badge.sizeToFit()
        let bw = badge.frame.width + 20
        badgeBox.frame = NSRect(x: bounds.width - bw - 4, y: 0, width: bw, height: badgeHeight)
        badge.frame = NSRect(x: 10, y: (badgeHeight - badge.frame.height) / 2,
                             width: badge.frame.width, height: badge.frame.height)
    }

    /// First show: soft flash. Refresh (after drawing): bounce + bright white
    /// flash + green glow + "Clipboard updated", so the change is clear.
    func flash(copied: Bool, refreshed: Bool = false, message: String? = nil) {
        var text: String
        if let message = message { text = message }
        else if !copied { text = refreshed ? "✓ Saved again" : "✓ Saved" }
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
        setHovering(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovering(false)
    }

    func setHovering(_ hovering: Bool) {
        guard isHovering != hovering else { return }
        isHovering = hovering
        onHoverChanged?(hovering)
        setButtonsVisible(hovering)
    }

    private func setButtonsVisible(_ visible: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            buttonBarBack.animator().alphaValue = visible ? 1 : 0
        }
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

private final class PreviewButton: NSButton {
    var kind: PreviewAction = .copy
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
