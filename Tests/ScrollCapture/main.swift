// swiftc -O SnapLens/Capture/{ScrollStitcher,ScrollDriver}.swift Tests/ScrollCapture/main.swift -o /tmp/scroll-tests && /tmp/scroll-tests
import Foundation
import CoreGraphics

let width = 128
func row(_ n: Int) -> [UInt8] {
    var bytes: [UInt8] = []
    for x in 0..<width {
        let v = UInt8(truncatingIfNeeded: (n * 113 + x * 59 + (n*x) % 97))
        bytes += [v, v, v, 255]
    }
    return bytes
}

func check(height: Int, bar: Int, offsets: [Int]) {
    let stitcher = ScrollStitcher(width: width, height: height, colorSpace: nil)
    func frame(_ offset: Int, _ h: Int) -> [UInt8] {
        (0..<h).flatMap { y in
            row(y < bar ? 5000+y : y >= h-bar ? 8000+h-y : offset+y)
        }
    }
    var furthest = 0
    for offset in offsets {
        let status = stitcher.add(frame: frame(offset,height))
        furthest = max(furthest,offset)
        precondition(stitcher.totalHeight == height+furthest, "offset \(offset), status \(status)")
        let cg = stitcher.makeImage()!
        let bytes = cg.dataProvider!.data! as Data
        precondition(bytes == Data(frame(0,height+furthest)), "Incorrect seam at \(offset)")
    }
}
check(height: 320, bar: 0, offsets: [0,1,29,79,79,105,4,0,65,123,290,300])
check(height: 300, bar: 28, offsets: [0,60,130,220,210,35,80,240,290,295])
check(height: 48, bar: 4, offsets: [0,12,24,36,35,42])
let s = ScrollStitcher(width: width, height: 200, colorSpace: nil)
let first = (0..<200).flatMap(row)
_ = s.add(frame: first)
guard case .lost = s.add(frame: (400..<600).flatMap(row)) else { fatalError("False match") }
guard case .appended(30) = s.add(frame: (30..<230).flatMap(row)) else { fatalError("Recovery failed") }
var driver = ScrollDriver(step: 100)
precondition(driver.next(.first, now: 0) == .scroll(100))
precondition(driver.next(.unchanged, now: 0.4) == .wait)
precondition(driver.next(.appended(60), now: 0.5) == .wait)
precondition(driver.next(.unchanged, now: 0.54) == .wait)
precondition(driver.next(.unchanged, now: 0.45) == .scroll(100))
precondition(driver.next(.unchanged, now: 0.85) == .scroll(50))
precondition(driver.next(.unchanged, now: 1.2) == .scroll(25))
precondition(driver.next(.unchanged, now: 1.9) == .finish)
var idle = ScrollDriver(step: 10)
for t in 0...2 { _ = idle.next(t == 0 ? .first : .unchanged, now: Double(t)) }
precondition(idle.next(.unchanged, now: 3) == .manual)
precondition(idle.next(.lost, now: 4) == .wait)
precondition(idle.next(.lost, now: 5.2) == .manual)
for distance in -120...120 {
    let ticks = ScrollDriver.pulses(for: distance)
    precondition(ticks.reduce(0,+) == distance)
    precondition(ticks.allSatisfy { $0 * distance > 0 && abs($0) <= 21 })
}
var retry = ScrollDriver(step: 81)
precondition(retry.next(.first, now: 0) == .scroll(81))
precondition(retry.next(.lost, now: 0.2) == .wait)
precondition(retry.next(.lost, now: 0.55) == .scroll(-41))
precondition(retry.next(.appended(40), now: 0.7) == .wait)
precondition(retry.next(.unchanged, now: 0.8) == .scroll(40))
precondition(retry.next(.lost, now: 1.2) == .wait)
precondition(retry.next(.lost, now: 1.55) == .scroll(-20))
precondition(retry.next(.lost, now: 2.0) == .scroll(-20))
precondition(retry.next(.lost, now: 2.5) == .manual)
print("Scroll stitching and timing tests passed")
import AppKit
let page = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:640,pixelsHigh:2400,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:page)
NSColor.white.setFill()
NSRect(x:0,y:0,width:640,height:2400).fill()
for i in 0..<100 {
 let title = "Message \(i) — " + String(repeating:"Sample ",count:i%6+1)
 (title as NSString).draw(at:NSPoint(x:20,y:i*24),withAttributes:[.font:NSFont.systemFont(ofSize:15),.foregroundColor:NSColor.black])
}
let full = page.cgImage!
let stitch = ScrollStitcher(width:640,height:480,colorSpace:full.colorSpace)
for y in [0,134,268,402,536,670,804,810,944,1078,1212,1346,1480,1614,1748,1882,1920] {
 let status = stitch.add(full.cropping(to:CGRect(x:0,y:y,width:640,height:480))!)
 if stitch.totalHeight != y+480 { print("failed",y,status,stitch.totalHeight);exit(1) }
}
print("Text capture passed:",stitch.totalHeight)
