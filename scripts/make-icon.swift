// Draws the app icon: the chord chart for G on guitar (320033), drawn like
// ChordView draws it in dark mode, with mint dots (the app's chord colour). Run: swift scripts/make-icon.swift
import AppKit

let size: CGFloat = 1024
// Optional arguments: a chart like 002210 (low E to high e) and an output path.
let args = CommandLine.arguments
let out = args.count > 2 ? args[2] : "App/Assets.xcassets/AppIcon.appiconset/icon.png"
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
let mint = rgb(0x63e6e2)              // AccentColor in dark mode
// G with the B string at the third fret too (320033), the "rock G": still
// a plain G major. A chart argument may use x for a muted string.
let frets = args.count > 1 ? args[1].map { $0 == "x" ? -1 : Int(String($0))! } : [3, 2, 0, 0, 3, 3]   // low E to high e
let fretCount = max(3, frets.max()!) + 1   // an empty fret below the lowest note
let left: CGFloat = 172, spacing: CGFloat = 136    // strings 172…852
let nutY: CGFloat = 310, fretH = 540 / CGFloat(fretCount)   // frets down to 850
let x = { (s: Int) in left + CGFloat(s) * spacing }
let bottom = nutY + CGFloat(fretCount) * fretH

ctx.setLineCap(.butt)
ctx.setStrokeColor(ink)
ctx.setLineWidth(9)
for s in frets.indices {               // strings
    ctx.move(to: CGPoint(x: x(s), y: nutY))
    ctx.addLine(to: CGPoint(x: x(s), y: bottom))
    ctx.strokePath()
}
for k in 1...fretCount {               // frets
    let y = nutY + CGFloat(k) * fretH
    ctx.move(to: CGPoint(x: x(0) - 4.5, y: y))
    ctx.addLine(to: CGPoint(x: x(5) + 4.5, y: y))
    ctx.strokePath()
}
ctx.setFillColor(ink)
ctx.fill(CGRect(x: x(0) - 4.5, y: nutY - 30, width: x(5) - x(0) + 9, height: 34))   // nut

// Markers as ChordView draws them: X over a muted string and a ring over an
// open one, above the nut; a mint dot mid-fret for a fretted note.
let markerY = nutY - 100, marker: CGFloat = 36
for (s, f) in frets.enumerated() {
    switch f {
    case -1:
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(14)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: x(s) - marker, y: markerY - marker))
        ctx.addLine(to: CGPoint(x: x(s) + marker, y: markerY + marker))
        ctx.move(to: CGPoint(x: x(s) + marker, y: markerY - marker))
        ctx.addLine(to: CGPoint(x: x(s) - marker, y: markerY + marker))
        ctx.strokePath()
    case 0:
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(13)
        ctx.strokeEllipse(in: CGRect(x: x(s) - marker, y: markerY - marker, width: 2 * marker, height: 2 * marker))
    default:
        let r: CGFloat = 56, y = nutY + (CGFloat(f) - 0.5) * fretH
        ctx.setFillColor(mint)
        ctx.fillEllipse(in: CGRect(x: x(s) - r, y: y - r, width: 2 * r, height: 2 * r))
    }
}

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print(out)
