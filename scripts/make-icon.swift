// Draws the app icon: the chord chart for C on guitar (x32010), drawn like
// ChordView draws it, in dark mode with orange dots. Run: swift scripts/make-icon.swift
import AppKit

let size: CGFloat = 1024
let out = "App/Assets.xcassets/AppIcon.appiconset/icon.png"
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: a)
}
// Work top-down, like the SwiftUI chart.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

ctx.setFillColor(rgb(0x000000))
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

let ink = rgb(0xffffff)
let orange = rgb(0xff9f0a)            // Color.orange in dark mode
let frets = [-1, 3, 2, 0, 1, 0]       // low E to high e; -1 is muted
let fretCount = 4
let left: CGFloat = 222, spacing: CGFloat = 116    // strings 222…802
let nutY: CGFloat = 282, fretH: CGFloat = 150      // frets down to 882
let x = { (s: Int) in left + CGFloat(s) * spacing }
let bottom = nutY + CGFloat(fretCount) * fretH

ctx.setLineCap(.butt)
ctx.setStrokeColor(ink)
for s in frets.indices {               // strings
    ctx.setLineWidth(9)
    ctx.move(to: CGPoint(x: x(s), y: nutY))
    ctx.addLine(to: CGPoint(x: x(s), y: bottom))
    ctx.strokePath()
}
for k in 1...fretCount {               // frets
    let y = nutY + CGFloat(k) * fretH
    ctx.setLineWidth(9)
    ctx.move(to: CGPoint(x: x(0) - 4.5, y: y))
    ctx.addLine(to: CGPoint(x: x(5) + 4.5, y: y))
    ctx.strokePath()
}
ctx.setFillColor(ink)
ctx.fill(CGRect(x: x(0) - 4.5, y: nutY - 30, width: x(5) - x(0) + 9, height: 34))   // nut

let markerY = nutY - 108, marker: CGFloat = 32
for (s, f) in frets.enumerated() {
    switch f {
    case -1:                           // muted: an X
        ctx.setLineWidth(14)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: x(s) - marker, y: markerY - marker))
        ctx.addLine(to: CGPoint(x: x(s) + marker, y: markerY + marker))
        ctx.move(to: CGPoint(x: x(s) + marker, y: markerY - marker))
        ctx.addLine(to: CGPoint(x: x(s) - marker, y: markerY + marker))
        ctx.strokePath()
    case 0:                            // open: a ring
        ctx.setLineWidth(12)
        ctx.strokeEllipse(in: CGRect(x: x(s) - marker, y: markerY - marker, width: 2 * marker, height: 2 * marker))
    default:                           // fretted: a dot mid-fret
        let r: CGFloat = 50, y = nutY + (CGFloat(f) - 0.5) * fretH
        ctx.setFillColor(orange)
        ctx.fillEllipse(in: CGRect(x: x(s) - r, y: y - r, width: 2 * r, height: 2 * r))
    }
}

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print(out)
