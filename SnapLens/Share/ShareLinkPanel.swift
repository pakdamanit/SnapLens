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
    private let markdownButton = NSButton(title: "Markdown", target: nil, action: nil)
    private let removeButton = NSButton(title: "Remove from web", target: nil, action: nil)
    private let retryButton = NSButton(title: "Retry", target: nil, action: nil)
    private let progressBar = NSProgressIndicator()
    private let hostLabel = NSTextField(labelWithString: "")
    private var link: String?

    /// Set by the coordinator.
    var onRetry: (() -> Void)?
    var onRemove: ((String) -> Void)?
    /// User picked another host in the "Upload to" menu (provider id or "auto").
    var onChangeHost: ((String) -> Void)?
    private let hostPicker = NSPopUpButton(frame: .zero, pullsDown: false)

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
        p.setLink(link, host: nil, canRemove: ShareUploader.canDelete(link))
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
        markdownButton.target = self
        markdownButton.action = #selector(markdownClicked)
        markdownButton.bezelStyle = .rounded
        markdownButton.toolTip = "Copy as Markdown image: ![](link)"
        removeButton.target = self
        removeButton.action = #selector(removeClicked)
        removeButton.bezelStyle = .rounded
        removeButton.contentTintColor = .systemRed
        removeButton.toolTip = "Delete the image from the host"
        retryButton.target = self
        retryButton.action = #selector(retryClicked)
        retryButton.bezelStyle = .rounded

        hostPicker.controlSize = .small
        hostPicker.font = .systemFont(ofSize: 11)
        hostPicker.addItem(withTitle: "Auto")
        hostPicker.lastItem?.representedObject = "auto"
        for p in ShareUploader.providers {
            hostPicker.addItem(withTitle: p.name)
            hostPicker.lastItem?.representedObject = p.id
        }
        hostPicker.target = self
        hostPicker.action = #selector(hostPicked)
        hostPicker.toolTip = "Upload this image to another host"

        progressBar.style = .bar
        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.controlSize = .small
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.widthAnchor.constraint(equalToConstant: 330).isActive = true
        hostLabel.font = .systemFont(ofSize: 11)
        hostLabel.textColor = .secondaryLabelColor

        let header = NSStackView(views: [status, spinner, hostLabel])
        header.spacing = 6
        let buttons = NSStackView(views: [linkField, copyButton, openButton])
        buttons.spacing = 6
        let uploadTo = NSTextField(labelWithString: "Upload to:")
        uploadTo.font = .systemFont(ofSize: 11)
        uploadTo.textColor = .secondaryLabelColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let extras = NSStackView(views: [markdownButton, removeButton, retryButton, spacer,
                                         uploadTo, hostPicker])
        extras.translatesAutoresizingMaskIntoConstraints = false
        extras.widthAnchor.constraint(greaterThanOrEqualToConstant: 400).isActive = true
        extras.spacing = 6
        let right = NSStackView(views: [header, progressBar, buttons, extras])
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
        hostLabel.stringValue = ""
        spinner.isHidden = false
        spinner.startAnimation(nil)
        progressBar.isHidden = false
        progressBar.doubleValue = 0
        linkField.stringValue = ""
        linkField.placeholderString = "Link will appear here"
        copyButton.isEnabled = false
        openButton.isEnabled = false
        markdownButton.isHidden = true
        removeButton.isHidden = true
        retryButton.isHidden = true
        resize()
    }

    /// Live progress from the upload that is furthest along.
    func setProgress(host: String, fraction: Double) {
        guard link == nil else { return }
        status.stringValue = fraction >= 0.999 ? "Checking link…" : "Uploading \(Int(fraction * 100))%"
        hostLabel.stringValue = "to \(host)"
        progressBar.doubleValue = fraction
    }

    /// Short state while a saved link is being re-checked.
    func setChecking() {
        status.stringValue = "Checking saved link…"
        hostLabel.stringValue = ""
        progressBar.isHidden = true
    }

    private func setLink(_ link: String, host: String?, canRemove: Bool) {
        self.link = link
        status.stringValue = "Link copied"
        status.textColor = .labelColor
        hostLabel.stringValue = host.map { "via \($0)" } ?? ""
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        progressBar.isHidden = true
        linkField.stringValue = link
        copyButton.title = "Copy"
        copyButton.isEnabled = true
        openButton.isEnabled = true
        markdownButton.isHidden = false
        markdownButton.title = "Markdown"
        removeButton.isHidden = !canRemove
        removeButton.isEnabled = true
        removeButton.title = "Remove from web"
        retryButton.isHidden = true
        resize()
    }

    func finish(link: String, host: String? = nil, canRemove: Bool = false) {
        setLink(link, host: host, canRemove: canRemove)
    }

    /// After "Remove from web" worked.
    func removed() {
        link = nil
        status.stringValue = "Removed from the web"
        status.textColor = .labelColor
        hostLabel.stringValue = ""
        linkField.stringValue = "The image was deleted from the host."
        copyButton.isEnabled = false
        openButton.isEnabled = false
        markdownButton.isHidden = true
        removeButton.isHidden = true
        retryButton.isHidden = false
        retryButton.title = "Share again"
        resize()
    }

    func removeFailed(_ message: String) {
        removeButton.isEnabled = true
        removeButton.title = "Remove from web"
        status.stringValue = message
        status.textColor = .systemRed
    }

    private func resize() {
        let size = panel.contentView?.fittingSize ?? panel.frame.size
        panel.setContentSize(size)
    }

    func updateThumbnail(_ image: NSImage) { imageView.image = image }

    func fail(_ message: String) {
        link = nil
        status.stringValue = "Share failed"
        status.textColor = .systemRed
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        hostLabel.stringValue = ""
        progressBar.isHidden = true
        linkField.stringValue = message.components(separatedBy: "\n").first ?? message
        linkField.toolTip = message          // full per-host details on hover
        copyButton.isEnabled = false
        openButton.isEnabled = false
        markdownButton.isHidden = true
        removeButton.isHidden = true
        retryButton.isHidden = false
        retryButton.title = "Retry"
        resize()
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

    @objc private func markdownClicked() {
        guard let link = link else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("![screenshot](\(link))", forType: .string)
        markdownButton.title = "Copied ✓"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.markdownButton.title = "Markdown"
        }
    }

    @objc private func removeClicked() {
        guard let link = link else { return }
        removeButton.isEnabled = false
        removeButton.title = "Removing…"
        onRemove?(link)
    }

    /// Shows the provider the next upload will use.
    func selectHost(_ id: String) {
        if let item = hostPicker.itemArray.first(where: { ($0.representedObject as? String) == id }) {
            hostPicker.select(item)
        }
    }

    @objc private func hostPicked() {
        guard let id = hostPicker.selectedItem?.representedObject as? String else { return }
        onChangeHost?(id)
    }

    @objc private func retryClicked() {
        onRetry?()
    }

    @objc private func openClicked() {
        guard let link = link, let url = URL(string: link) else { return }
        NSWorkspace.shared.open(url)
    }

    func windowWillClose(_ notification: Notification) {
        if ShareLinkPanel.current === self { ShareLinkPanel.current = nil }
    }
}
