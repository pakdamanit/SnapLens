import AppKit

/// Small window that shows the share link with Copy / Open buttons.
/// Appears at once with "Uploading…", then shows the link (or the error).
final class ShareLinkPanel: NSObject, NSWindowDelegate {
    private static var current: ShareLinkPanel?

    private let panel: NSPanel
    private let status = NSTextField(labelWithString: "Uploading…")
    private let spinner = NSProgressIndicator()
    private let linkField = NSTextField()
    private let copyButton = NSButton(title: "Copy", target: nil, action: nil)
    private let openButton = NSButton(title: "Open", target: nil, action: nil)
    private var link: String?

    /// Shows the panel (reusing the open one) in the uploading state.
    @discardableResult
    static func showUploading(thumbnail: NSImage?) -> ShareLinkPanel {
        let p = current ?? ShareLinkPanel()
        current = p
        p.setThumbnail(thumbnail)
        p.setUploading()
        p.present()
        return p
    }

    /// Shows the panel with a finished link.
    static func show(link: String, thumbnail: NSImage?) {
        let p = current ?? ShareLinkPanel()
        current = p
        p.setThumbnail(thumbnail)
        p.setLink(link)
        p.present()
    }

    private let imageView = NSImageView()

    private override init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 120),
                        styleMask: [.titled, .closable, .fullSizeContentView],
                        backing: .buffered, defer: false)
        super.init()
        panel.title = "Share Link"
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        panel.delegate = self

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 6
        imageView.layer?.masksToBounds = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.widthAnchor.constraint(equalToConstant: 64).isActive = true
        imageView.heightAnchor.constraint(equalToConstant: 64).isActive = true

        status.font = .systemFont(ofSize: 13, weight: .semibold)
        spinner.style = .spinning
        spinner.controlSize = .small

        linkField.isEditable = false
        linkField.isSelectable = true
        linkField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        linkField.lineBreakMode = .byTruncatingMiddle
        linkField.cell?.usesSingleLineMode = true
        linkField.translatesAutoresizingMaskIntoConstraints = false
        linkField.widthAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true

        copyButton.target = self
        copyButton.action = #selector(copyClicked)
        copyButton.bezelStyle = .rounded
        copyButton.keyEquivalent = "\r"
        openButton.target = self
        openButton.action = #selector(openClicked)
        openButton.bezelStyle = .rounded

        let header = NSStackView(views: [status, spinner])
        header.spacing = 6
        let buttons = NSStackView(views: [linkField, copyButton, openButton])
        buttons.spacing = 6
        let right = NSStackView(views: [header, buttons])
        right.orientation = .vertical
        right.alignment = .leading
        right.spacing = 8
        let root = NSStackView(views: [imageView, right])
        root.spacing = 12
        root.alignment = .centerY
        root.edgeInsets = NSEdgeInsets(top: 30, left: 16, bottom: 16, right: 16)
        root.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        panel.contentView = content
    }

    // MARK: - States

    private func setThumbnail(_ image: NSImage?) {
        imageView.image = image ?? NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
    }

    private func setUploading() {
        link = nil
        status.stringValue = "Uploading…"
        status.textColor = .labelColor
        spinner.isHidden = false
        spinner.startAnimation(nil)
        linkField.stringValue = ""
        linkField.placeholderString = "Link will appear here"
        copyButton.isEnabled = false
        openButton.isEnabled = false
    }

    private func setLink(_ link: String) {
        self.link = link
        status.stringValue = "Link copied"
        status.textColor = .labelColor
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        linkField.stringValue = link
        copyButton.title = "Copy"
        copyButton.isEnabled = true
        openButton.isEnabled = true
    }

    func finish(link: String) { setLink(link) }

    func updateThumbnail(_ image: NSImage) { imageView.image = image }

    func fail(_ message: String) {
        link = nil
        status.stringValue = "Share failed"
        status.textColor = .systemRed
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        linkField.stringValue = message
        copyButton.isEnabled = false
        openButton.isEnabled = false
    }

    private func present() {
        let size = panel.contentView?.fittingSize ?? NSSize(width: 440, height: 120)
        panel.setContentSize(size)
        if !panel.isVisible {
            // Top center of the screen with the mouse.
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
            if let vf = screen?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: vf.midX - panel.frame.width / 2,
                                             y: vf.maxY - panel.frame.height - 60))
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    // MARK: - Actions

    @objc private func copyClicked() {
        guard let link = link else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(link, forType: .string)
        copyButton.title = "Copied ✓"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.copyButton.title = "Copy"
        }
    }

    @objc private func openClicked() {
        guard let link = link, let url = URL(string: link) else { return }
        NSWorkspace.shared.open(url)
    }

    func windowWillClose(_ notification: Notification) {
        if ShareLinkPanel.current === self { ShareLinkPanel.current = nil }
    }
}
