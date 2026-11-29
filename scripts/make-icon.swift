// Draws the app icon: the chord chart for F13 on guitar (111233), drawn like
// ChordView draws it in dark mode, spelling CHORDY in orange. Run: swift scripts/make-icon.swift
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
let orange = rgb(0xff9f0a)            // Color.orange in dark mode
// F13 (111233), barred at the first fret: a full six-string shape that only
// steps down, so CHORDY reads from top left to bottom right.
let frets = args.count > 1 ? args[1].map { Int(String($0))! } : [1, 1, 1, 2, 3, 3]   // low E to high e
let letters = Array("CHORDY")
let fretCount = max(3, frets.max()!)
let left: CGFloat = 172, spacing: CGFloat = 136    // strings 172…852
let nutY: CGFloat = 340, fretH = 540 / CGFloat(fretCount)   // frets down to 880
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

// Each letter is centred on its string: above the nut if open, mid-fret if
// fretted.
let base = NSFont.systemFont(ofSize: 190, weight: .black)
let font = NSFont(descriptor: base.fontDescriptor.withDesign(.rounded)!, size: 190)! as CTFont
var placed: [(path: CGPath, y: CGFloat, fretted: Bool)] = []
for (s, f) in frets.enumerated() {
    var ch = [UniChar](String(letters[s]).utf16), glyph = CGGlyph()
    CTFontGetGlyphsForCharacters(font, &ch, &glyph, 1)
    var flip = CGAffineTransform(scaleX: 1, y: -1)
    let path = CTFontCreatePathForGlyph(font, glyph, &flip)!
    let box = path.boundingBoxOfPath
    let cy = f == 0 ? nutY - 120 : nutY + (CGFloat(f) - 0.5) * fretH
    var move = CGAffineTransform(translationX: x(s) - box.midX, y: cy - box.midY)
    placed.append((path.copy(using: &move)!, cy, f > 0))
}
// Black discs clear the grid behind fretted letters; all of them go down
// first so a neighbour's disc can't cover part of a letter.
ctx.setFillColor(rgb(0x000000))
for (s, p) in placed.enumerated() where p.fretted {
    let r: CGFloat = 82
    ctx.fillEllipse(in: CGRect(x: x(s) - r, y: p.y - r, width: 2 * r, height: 2 * r))
}
ctx.setFillColor(orange)
for p in placed { ctx.addPath(p.path) }
ctx.fillPath()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print(out)
