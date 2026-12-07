import Foundation
import AppKit

enum CaptureStorage {
    static func ensureFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Builds a timestamped, collision-free file URL in the given folder.
    static func newURL(for ext: String, in folder: URL) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let base = "SnapLens-\(formatter.string(from: Date()))"

        var url = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base)-\(counter)").appendingPathExtension(ext)
            counter += 1
        }
        return url
    }

    /// Moves old SnapLens captures to the Trash. Only touches files this app
    /// made ("SnapLens-*.png" / ".mp4"), never other files in the folder.
    @discardableResult
    static func trashOldCaptures(in folder: URL, olderThanDays days: Int) -> Int {
        guard days > 0 else { return 0 }
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        guard let files = try? fm.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]) else { return 0 }

        var removed = 0
        for url in files {
            guard url.lastPathComponent.hasPrefix("SnapLens-"),
                  ["png", "mp4"].contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(
                      forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate,
                  modified < cutoff else { continue }
            if (try? fm.trashItem(at: url, resultingItemURL: nil)) != nil { removed += 1 }
        }
        return removed
    }

    static func writePNG(_ image: NSImage, to url: URL) throws {
        guard let png = pngData(of: image) else {
            throw NSError(domain: "SnapLens", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Could not encode PNG"])
        }
        try png.write(to: url, options: .atomic)
    }

    /// PNG straight from the image's pixels (lossless, no TIFF round trip).
    static func pngData(of image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        rep.size = image.size   // keeps the right DPI on Retina screens
        return rep.representation(using: .png, properties: [:])
    }
}
