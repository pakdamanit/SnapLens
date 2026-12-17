import AppKit
import CoreGraphics
import ScreenCaptureKit

/// Captures a region of a screen using ScreenCaptureKit.
/// `rect` is in points, with a top-left origin (the overlay view is flipped),
/// relative to the top-left corner of the given screen.
///
/// SnapLens's own windows (the selection overlay) are excluded from the capture
/// via the content filter, so the gray dim never bakes into the image — no
/// timing hack, no waiting for the compositor.
enum ScreenshotCapture {
    struct FrozenFrame {
        let pixels: CGImage
        let size: CGSize

        func crop(_ rect: CGRect) -> NSImage? {
            let region = rect.intersection(CGRect(origin: .zero, size: size))
            guard !region.isEmpty else { return nil }
            let pixelRect = region.applying(CGAffineTransform(
                scaleX: CGFloat(pixels.width) / size.width,
                y: CGFloat(pixels.height) / size.height))
            guard let cropped = pixels.cropping(to: pixelRect) else { return nil }
            return NSImage(cgImage: cropped, size: region.size)
        }
    }

    /// Take all frames before activating SnapLens, while transient UI is still visible.
    @MainActor
    static func freeze(_ screens: [NSScreen]) async -> [CGDirectDisplayID: FrozenFrame]? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true) else { return nil }
        return await withTaskGroup(of: (CGDirectDisplayID, FrozenFrame)?.self) { group in
            for screen in screens {
                let size = screen.frame.size
                guard let id = screen.displayID,
                      let (filter, config) = makeFilter(content: content, displayID: id,
                          rect: CGRect(origin: .zero, size: size), scale: screen.backingScaleFactor)
                else { return nil }
                group.addTask {
                    guard let pixels = try? await SCScreenshotManager.captureImage(
                        contentFilter: filter, configuration: config) else { return nil }
                    return (id, FrozenFrame(pixels: pixels, size: size))
                }
            }
            var frames: [CGDirectDisplayID: FrozenFrame] = [:]
            for await result in group {
                guard let (id, frame) = result else { return nil }
                frames[id] = frame
            }
            return frames
        }
    }

    /// Captures one window by itself (like ⌘⇧4 then Space). Works even if other
    /// windows cover part of it. No shadow, full Retina pixels.
    static func captureWindow(id: CGWindowID) async -> NSImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true),
              let window = content.windows.first(where: { $0.windowID == id }) else {
            return nil
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let size = filter.contentRect.size
        let scale = CGFloat(filter.pointPixelScale)

        let config = SCStreamConfiguration()
        config.width = Int((size.width * scale).rounded())
        config.height = Int((size.height * scale).rounded())
        config.captureResolution = .best
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        do {
            let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter,
                                                                     configuration: config)
            return NSImage(cgImage: cgImage, size: size)
        } catch {
            return nil
        }
    }

    /// Builds the capture setup for a region. Reusable for many frames in a row
    /// (scrolling capture), which is much faster than rebuilding it each time.
    static func makeFilter(displayID: CGDirectDisplayID, rect: NSRect,
                           scale: CGFloat) async -> (SCContentFilter, SCStreamConfiguration)? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true) else { return nil }
        return makeFilter(content: content, displayID: displayID, rect: rect, scale: scale)
    }

    private static func makeFilter(content: SCShareableContent, displayID: CGDirectDisplayID,
                                   rect: NSRect, scale: CGFloat) -> (SCContentFilter, SCStreamConfiguration)? {
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            return nil
        }

        // Exclude our own windows (the selection overlay) so the dim is gone.
        let ownBundleID = Bundle.main.bundleIdentifier
        let ownWindows = content.windows.filter {
            $0.owningApplication?.bundleIdentifier == ownBundleID
        }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)

        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: rect.minX, y: rect.minY,
                                   width: rect.width, height: rect.height)
        // Exact screen pixels, no resampling: output size == source size * scale.
        config.width = Int((rect.width * scale).rounded())
        config.height = Int((rect.height * scale).rounded())
        config.scalesToFit = false
        config.captureResolution = .best
        config.showsCursor = false
        return (filter, config)
    }
}
