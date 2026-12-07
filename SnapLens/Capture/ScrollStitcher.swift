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
    private var started = false
    /// Row of `reference` where the stitched image currently ends.
    private var covered = 0

    init(width: Int, height: Int, colorSpace: CGColorSpace?) {
        self.width = width
        self.height = height
        self.bytesPerRow = width * 4
        self.colorSpace = colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
    }

    /// Height in pixels of the result if we stopped now.
    var totalHeight: Int {
        started ? stitched.count / bytesPerRow + max(0, height - covered) : height
    }

    // MARK: - Adding frames

    func add(_ image: CGImage) -> Status {
        guard image.width == width, image.height == height,
              let frame = pixels(of: image) else { return .lost }
        return add(frame: frame)
    }

    func add(frame: [UInt8]) -> Status {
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
        let minOverlap = max(24, span / 6)
        guard span > minOverlap + 2 else { return .lost }
        let maxShift = span - minOverlap

        // Find the shift s where reference[y] == frame[y - s].
        // Cost = share of detailed rows that do NOT line up. Flat rows (plain
        // background) are skipped: they match at any shift and prove nothing.
        let tolerance = Int32(width) * 3
        let minRows = 12
        var bestShift = 0
        var bestCost = Double.greatestFiniteMagnitude
        for magnitude in 0...maxShift {
            for s in (magnitude == 0 ? [0] : [magnitude, -magnitude]) {
                let from = max(lo, lo + s), to = min(hi, hi + s)
                var rows = 0
                var good = 0
                var y = from
                while y < to {
                    if referenceDetail[y] || detail[y - s] {
                        rows += 1
                        if rowDiff(referenceSig, y, sig, y - s) < tolerance { good += 1 }
                    }
                    y += 2
                }
                guard rows >= minRows else { continue }
                let cost = 1 - Double(good) / Double(rows)
                // Strictly better only: on a tie the smaller shift (seen first) wins.
                if cost < bestCost - 1e-6 {
                    bestCost = cost
                    bestShift = s
                }
            }
        }

        // At least 70% of the detailed rows must line up.
        guard bestCost < 0.3 else { return .lost }
        let s = bestShift
        if s == 0 { return .unchanged }

        if !started {
            if s < 0 {                    // scrolled up before anything was kept
                reference = frame
                referenceSig = sig
                referenceDetail = detail
                return .scrolledUp
            }
            started = true
            covered = hi
            stitched.append(contentsOf: reference[0 ..< hi * bytesPerRow])
        }

        // Reference row `covered` is frame row `covered - s`.
        let start = max(0, covered - s)
        let end = max(start, hi)
        let added = end - start
        if added > 0, start < h {
            stitched.append(contentsOf: frame[start * bytesPerRow ..< min(end, h) * bytesPerRow])
        }
        covered = end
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
        } else if covered < height {
            // Rows below the stitched part of the last frame (sticky footer, tail).
            data.append(contentsOf: reference[covered * bytesPerRow ..< height * bytesPerRow])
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
        frame.withUnsafeBufferPointer { px in
            sig.withUnsafeMutableBufferPointer { out in
                for y in 0 ..< height {
                    let row = y * stride
                    for x in 0 ..< w {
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
