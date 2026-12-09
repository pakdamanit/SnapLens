import AppKit
import Combine

final class AppState: ObservableObject {
    @Published var isRecording = false
    @Published var lastCaptureURL: URL?
    @Published var recordingDuration: TimeInterval = 0

    @Published var saveFolder: URL {
        didSet { defaults.set(saveFolder.path, forKey: Keys.saveFolder) }
    }
    @Published var copyImageToClipboard: Bool {
        didSet { defaults.set(copyImageToClipboard, forKey: Keys.copyImage) }
    }
    @Published var copyFileToClipboard: Bool {
        didSet { defaults.set(copyFileToClipboard, forKey: Keys.copyFile) }
    }
    @Published var revealInFinder: Bool {
        didSet { defaults.set(revealInFinder, forKey: Keys.reveal) }
    }
    @Published var showCursor: Bool {
        didSet { defaults.set(showCursor, forKey: Keys.cursor) }
    }
    @Published var showDrawingTools: Bool {
        didSet { defaults.set(showDrawingTools, forKey: Keys.drawingTools) }
    }
    /// Days to keep captures. 0 = keep forever.
    @Published var autoDeleteDays: Int {
        didSet {
            defaults.set(autoDeleteDays, forKey: Keys.autoDeleteDays)
            cleanOldCaptures()
        }
    }
    // Recent captures shown in the menu (newest first).
    @Published var recentCaptures: [URL] = []
    // file path -> public link, for images already shared.
    @Published var shareLinks: [String: String] {
        didSet { defaults.set(shareLinks, forKey: Keys.shareLinks) }
    }
    // File paths being uploaded right now.
    @Published var sharing: Set<String> = []
    // Short status line in the menu ("Copied", "Link copied").
    @Published var menuMessage: String?

    @Published var proxyMode: String {
        didSet { defaults.set(proxyMode, forKey: Keys.proxyMode) }
    }
    @Published var proxyType: String {
        didSet { defaults.set(proxyType, forKey: Keys.proxyType) }
    }
    @Published var proxyHost: String {
        didSet { defaults.set(proxyHost, forKey: Keys.proxyHost) }
    }
    @Published var proxyPort: String {
        didSet { defaults.set(proxyPort, forKey: Keys.proxyPort) }
    }

    @Published var shareProvider: String {
        didSet { defaults.set(shareProvider, forKey: Keys.shareProvider) }
    }
    @Published var shareFallback: Bool {
        didSet { defaults.set(shareFallback, forKey: Keys.shareFallback) }
    }
    @Published var imgbbKey: String {
        didSet { defaults.set(imgbbKey, forKey: Keys.imgbbKey) }
    }

    var shareOptions: ShareOptions {
        ShareOptions(provider: shareProvider, fallback: shareFallback, imgbbKey: imgbbKey)
    }

    var proxySettings: ProxySettings {
        ProxySettings(mode: proxyMode, type: proxyType,
                      host: proxyHost.trimmingCharacters(in: .whitespaces),
                      port: Int(proxyPort.trimmingCharacters(in: .whitespaces)) ?? 0)
    }

    @Published var launchAtLogin: Bool {
        didSet { LoginItem.setEnabled(launchAtLogin) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let saveFolder = "saveFolder"
        static let copyImage = "copyImageToClipboard"
        static let copyFile = "copyFileToClipboard"
        static let reveal = "revealInFinder"
        static let cursor = "showCursor"
        static let drawingTools = "showDrawingTools"
        static let shareLinks = "shareLinks"
        static let proxyMode = "proxyMode"
        static let shareProvider = "shareProvider"
        static let shareFallback = "shareFallback"
        static let imgbbKey = "imgbbKey"
        static let proxyType = "proxyType"
        static let proxyHost = "proxyHost"
        static let proxyPort = "proxyPort"
        static let autoDeleteDays = "autoDeleteDays"
    }

    init() {
        let d = UserDefaults.standard
        let savedPath = d.string(forKey: Keys.saveFolder)
        self.saveFolder = savedPath.map { URL(fileURLWithPath: $0) } ?? AppState.defaultFolder()

        self.copyImageToClipboard = d.object(forKey: Keys.copyImage) as? Bool ?? true
        self.copyFileToClipboard = d.object(forKey: Keys.copyFile) as? Bool ?? true
        self.revealInFinder = d.object(forKey: Keys.reveal) as? Bool ?? false
        self.showCursor = d.object(forKey: Keys.cursor) as? Bool ?? true
        self.showDrawingTools = d.object(forKey: Keys.drawingTools) as? Bool ?? true
        self.autoDeleteDays = d.object(forKey: Keys.autoDeleteDays) as? Int ?? 30
        // Drop links from hosts that went dead so those images upload again.
        self.shareLinks = (d.dictionary(forKey: Keys.shareLinks) as? [String: String] ?? [:])
            .filter { !ShareUploader.isDeadLink($0.value) }
        self.proxyMode = d.string(forKey: Keys.proxyMode) ?? "system"
        self.shareProvider = d.string(forKey: Keys.shareProvider) ?? "auto"
        self.shareFallback = d.object(forKey: Keys.shareFallback) as? Bool ?? true
        self.imgbbKey = d.string(forKey: Keys.imgbbKey) ?? ""
        self.proxyType = d.string(forKey: Keys.proxyType) ?? "http"
        self.proxyHost = d.string(forKey: Keys.proxyHost) ?? ""
        self.proxyPort = d.string(forKey: Keys.proxyPort) ?? ""
        self.launchAtLogin = LoginItem.isEnabled
    }

    /// Re-reads the save folder for the newest captures.
    func refreshRecent(limit: Int = 6) {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: saveFolder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        let dated = files.compactMap { url -> (URL, Date)? in
            guard ["png", "mp4"].contains(url.pathExtension.lowercased()),
                  let date = (try? url.resourceValues(forKeys: Set(keys)))?.contentModificationDate
            else { return nil }
            return (url, date)
        }
        let newest = dated.sorted { $0.1 > $1.1 }.prefix(limit).map { $0.0 }
        if newest != recentCaptures { recentCaptures = newest }
    }

    func flash(_ message: String) {
        menuMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.menuMessage == message { self?.menuMessage = nil }
        }
    }

    /// Moves captures older than the chosen age to the Trash (off the main thread).
    func cleanOldCaptures() {
        let days = autoDeleteDays
        let folder = saveFolder
        guard days > 0 else { return }
        DispatchQueue.global(qos: .utility).async {
            CaptureStorage.trashOldCaptures(in: folder, olderThanDays: days)
        }
    }

    static func defaultFolder() -> URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Pictures")
        return pictures.appendingPathComponent("SnapLens", isDirectory: true)
    }
}
