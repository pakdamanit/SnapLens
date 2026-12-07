import AppKit
import CoreGraphics

let S = 1024
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"

let img = NSImage(size: NSSize(width: S, height: S))
img.lockFocusFlipped(true)
let ctx = NSGraphicsContext.current!.cgContext
ctx.interpolationQuality = .high

// Background: blue gradient rounded square.
let bgPath = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: S, height: S),
                          xRadius: 228, yRadius: 228)
bgPath.addClip()

let cs = CGColorSpaceCreateDeviceRGB()
let colors = [
    NSColor(srgbRed: 0.30, green: 0.58, blue: 0.96, alpha: 1).cgColor,
    NSColor(srgbRed: 0.16, green: 0.40, blue: 0.86, alpha: 1).cgColor
] as CFArray
let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(grad,
                       start: CGPoint(x: 0, y: CGFloat(S)),
                       end: CGPoint(x: 0, y: 0),
                       options: [])

func bracket(_ corner: CGPoint, dx: CGFloat, dy: CGFloat, len: CGFloat, w: CGFloat) {
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(w)
    ctx.setLineCap(.round)
    // horizontal
    ctx.move(to: corner)
    ctx.addLine(to: CGPoint(x: corner.x + dx * len, y: corner.y))
    ctx.strokePath()
    // vertical
    ctx.move(to: corner)
    ctx.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * len))
    ctx.strokePath()
}

let pad: CGFloat = 150
let len: CGFloat = 130
let w: CGFloat = 36
let r = CGFloat(S)
bracket(CGPoint(x: pad, y: pad), dx: 1, dy: 1, len: len, w: w)              // top-left
bracket(CGPoint(x: r - pad, y: pad), dx: -1, dy: 1, len: len, w: w)         // top-right
bracket(CGPoint(x: pad, y: r - pad), dx: 1, dy: -1, len: len, w: w)         // bottom-left
bracket(CGPoint(x: r - pad, y: r - pad), dx: -1, dy: -1, len: len, w: w)    // bottom-right

// Center lens.
let center = CGPoint(x: r / 2, y: r / 2)
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillEllipse(in: CGRect(x: center.x - 150, y: center.y - 150, width: 300, height: 300))
ctx.setFillColor(NSColor(srgbRed: 0.16, green: 0.40, blue: 0.86, alpha: 1).cgColor)
ctx.fillEllipse(in: CGRect(x: center.x - 92, y: center.y - 92, width: 184, height: 184))
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillEllipse(in: CGRect(x: center.x - 40, y: center.y - 40, width: 80, height: 80))

img.unlockFocus()

guard let tiff = img.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("Could not render PNG")
}
try! png.write(to: URL(fileURLWithPath: outPath))
print("wrote \(outPath)")
