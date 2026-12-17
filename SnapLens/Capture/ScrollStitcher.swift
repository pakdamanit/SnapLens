import CoreGraphics
import Foundation

/// Joins many frames of the same screen region, taken while the user scrolls,
/// into one tall image.
///
/// How: each new frame is compared with the last accepted frame. We look for the
/// vertical shift where both frames show the same rows, then append only the
/// rows that are new. Rows that never move (sticky header / footer) are detected
/// and left out of the matching.
///
/// The match is a vote, not an average: a shift wins when most rows with detail
/// line up. So a band that keeps changing (a see-through sticky bar, a video,
/// a scrollbar) cannot spoil an otherwise good match.
final class ScrollStitcher {
    enum Status {
        case first          // first frame stored
        case unchanged      // nothing moved
        case appended(Int)  // new rows added
        case scrolledUp     // user scrolled back, nothing added
        case lost           // could not line the frame up (scrolled too fast)
    }

    let width: Int
    let height: Int
    private let colorSpace: CGColorSpace
    private let bytesPerRow: Int
    private let buckets = 32
    private let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue

    private var reference: [UInt8] = []     // last accepted frame, RGBX
    private var referenceSig: [Int32] = []  // per-row signature of `reference`
    private var referenceDetail: [Bool] = [] // rows of `reference` that have detail
    private var stitched: [UInt8] = []      // finished rows, top to bottom
    // Keep the furthest viewport intact when the user scrolls back up.
    private var tail: [UInt8] = []
    private var started = false
    /// Absolute page positions of the current and furthest accepted frames.
    private var offset = 0
    private var furthest = 0

    init(width: Int, height: Int, colorSpace: CGColorSpace?) {
        self.width = width
        self.height = height
        self.bytesPerRow = width * 4
        self.colorSpace = colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
    }

    /// Height in pixels of the result if we stopped now.
    var totalHeight: Int {
        height + furthest
    }

    // MARK: - Adding frames

    func add(_ image: CGImage) -> Status {
        guard image.width == width, image.height == height,
              let frame = pixels(of: image) else { return .lost }
        return add(frame: frame)
    }

    func add(frame: [UInt8]) -> Status {
        guard frame.count == bytesPerRow * height else { return .lost }
        let sig = signature(of: frame)
        let detail = detailRows(of: sig)
        guard !reference.isEmpty else {
            reference = frame
            referenceSig = sig
            referenceDetail = detail
            return .first
        }

        let h = height
        let same = Int32(width)          // rows count as equal below ~1 per pixel
        // Rows that did not move at the top / bottom (sticky bars, or no scroll).
        var top = 0
        while top < h, rowDiff(referenceSig, top, sig, top) < same { top += 1 }
        if top == h { return .unchanged }
        var bottom = 0
        while bottom < h - top, rowDiff(referenceSig, h - 1 - bottom, sig, h - 1 - bottom) < same {
            bottom += 1
        }

        let lo = top, hi = h - bottom    // rows that scroll: lo ..< hi
        let span = hi - lo
        // A blinking caret or a small animation is not a scroll.
        if span < 6 { return .unchanged }
        let minOverlap = max(10, span / 5)
        guard span > minOverlap else { return .lost }
        let maxShift = span - minOverlap
        let tolerance = Int32(width) * 3
        let minRows = min(12, max(4, span / 12))
        var bestShift = 0
        var bestScore = 0.0
        // Sample both parities on short selections. Score real evidence of
        // movement, so stationary sidebars cannot outvote the moving text.
        let stride = span > 240 ? 2 : 1
        for magnitude in 1...maxShift {
            for s in [magnitude, -magnitude] {
                let from = max(lo, lo + s), to = min(hi, hi + s)
                var rows = 0, good = 0, moved = 0
                var y = from
                while y < to {
                    if referenceDetail[y] || detail[y - s] {
                        rows += 1
                        if rowDiff(referenceSig, y, sig, y - s) < tolerance {
                            good += 1
                            if rowDiff(referenceSig, y, sig, y) >= tolerance { moved += 1 }
                        }
                    }
                    y += stride
                }
                guard rows >= minRows, moved >= max(3, minRows / 2) else { continue }
                let ratio = Double(good) / Double(rows)
                guard ratio >= 0.72 else { continue }
                // A tiny coincidental match must not beat a much longer overlap.
                let score = ratio - 0.12 / sqrt(Double(moved))
                if score > bestScore {
                    bestShift = s
                    bestScore = score
                }
            }
        }
        let s = bestShift
        if s == 0 {
            var changed = 0
            for y in lo..<hi where rowDiff(referenceSig, y, sig, y) >= tolerance {
                changed += 1
            }
            return changed <= max(4, h / 60) ? .unchanged : .lost
        }

        if !started && s < 0 {
            reference = frame
            referenceSig = sig
            referenceDetail = detail
            return .scrolledUp
        }
        offset += s
        let added = max(0, offset - furthest)
        if added > 0 {
            // Cut inside the overlap, away from sticky bars and loading edges.
            // Keep the rest of the newest viewport unmodified until the next cut.
            let seam = max(stitched.count / bytesPerRow, furthest + (lo + hi + added) / 2)
            let start = stitched.count / bytesPerRow - furthest
            let end = seam - furthest
            let previous = started ? tail : reference
            if end > start {
                stitched.append(contentsOf: previous[start * bytesPerRow ..< end * bytesPerRow])
            }
            tail = frame
            furthest = offset
            started = true
        }
        reference = frame
        referenceSig = sig
        referenceDetail = detail
        return added > 0 ? .appended(added) : .scrolledUp
    }

    // MARK: - Result

    func makeImage() -> CGImage? {
        guard !reference.isEmpty else { return nil }
        var data = stitched
        if !started {
            data = reference
        } else {
            let start = data.count / bytesPerRow - furthest
            data.append(contentsOf: tail[(start * bytesPerRow)...])
        }
        let rows = data.count / bytesPerRow
        guard rows > 0, let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: width, height: rows, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                       provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
    }

    // MARK: - Helpers

    private func pixels(of image: CGImage) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                      space: colorSpace, bitmapInfo: bitmapInfo) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? buffer : nil
    }

    /// Per row: brightness summed in `buckets` column groups. Cheap to compare.
    private func signature(of frame: [UInt8]) -> [Int32] {
        var sig = [Int32](repeating: 0, count: height * buckets)
        let w = width, b = buckets, stride = bytesPerRow
        // Ignore narrow edge strips where transient scrollbars appear.
        frame.withUnsafeBufferPointer { px in
            sig.withUnsafeMutableBufferPointer { out in
                for y in 0 ..< height {
                    let row = y * stride
                    for x in (w / 32) ..< (w - w / 32) {
                        let i = row + x * 4
                        out[y * b + x * b / w] += Int32(px[i]) + Int32(px[i + 1]) + Int32(px[i + 2])
                    }
                }
            }
        }
        return sig
    }

    /// Rows that differ from the row above or below: text, edges, images.
    private func detailRows(of sig: [Int32]) -> [Bool] {
        var out = [Bool](repeating: false, count: height)
        let limit = Int32(width)
        guard height > 1 else { return out }
        for y in 1 ..< height where rowDiff(sig, y, sig, y - 1) >= limit {
            out[y] = true
            out[y - 1] = true
        }
        return out
    }

    private func rowDiff(_ a: [Int32], _ ya: Int, _ b: [Int32], _ yb: Int) -> Int32 {
        var sum: Int32 = 0
        let ia = ya * buckets, ib = yb * buckets
        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                for k in 0 ..< buckets { sum += abs(pa[ia + k] - pb[ib + k]) }
            }
        }
        return sum
    }
}
