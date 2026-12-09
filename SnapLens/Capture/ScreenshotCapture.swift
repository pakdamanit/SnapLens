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
    static func capture(screen: NSScreen, rect: NSRect) async -> NSImage? {
        guard let displayID = screen.displayID,
              let (filter, config) = await makeFilter(displayID: displayID, rect: rect,
                                                      scale: screen.backingScaleFactor) else {
            return nil
        }
        do {
            let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter,
                                                                     configuration: config)
            return NSImage(cgImage: cgImage,
                           size: NSSize(width: rect.width, height: rect.height))
        } catch {
            return nil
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
            false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == displayID }) else {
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
