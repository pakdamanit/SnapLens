import AppKit
import ImageIO

/// Small, cached previews for the menu. Decodes a reduced-size copy off the
/// main thread, so opening the menu never waits on full-size images.
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()

    private func key(for url: URL) -> NSString {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(url.path)|\(modified)" as NSString
    }

    func cached(for url: URL) -> NSImage? {
        cache.object(forKey: key(for: url))
    }

    func thumbnail(for url: URL, maxPixel: Int = 240) async -> NSImage? {
        let cacheKey = key(for: url)
        if let hit = cache.object(forKey: cacheKey) { return hit }
        let image = await Task.detached(priority: .userInitiated) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        if let image = image { cache.setObject(image, forKey: cacheKey) }
        return image
    }
}
