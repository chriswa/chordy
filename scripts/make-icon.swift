// Draws the app icon: a zoomed-in fretboard. Run: swift scripts/make-icon.swift
import AppKit

let size = 1024
let out = "App/Assets.xcassets/AppIcon.appiconset/icon.png"
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: a)
}
func linear(_ colors: [CGColor], _ locs: [CGFloat], from: CGPoint, to: CGPoint) {
    let g = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locs)!
    ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
var seed: UInt64 = 7
func rand() -> CGFloat {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return CGFloat(seed >> 33) / CGFloat(1 << 31)
}

// Tilt the whole board, and overdraw so the corners stay covered.
ctx.translateBy(x: 512, y: 512)
ctx.rotate(by: -0.30)
ctx.translateBy(x: -512, y: -512)
let board = CGRect(x: -400, y: -400, width: 1824, height: 1824)

// Rosewood.
ctx.saveGState()
ctx.clip(to: board)
linear([rgb(0x4a2a19), rgb(0x2b170d), rgb(0x3a2013)], [0, 0.55, 1],
       from: CGPoint(x: 0, y: 1400), to: CGPoint(x: 0, y: -400))
for _ in 0..<900 {           // grain runs along the neck
    let y = -400 + rand() * 1824
    let x = -400 + rand() * 1824
    let len = 150 + rand() * 700
    ctx.setStrokeColor(rand() < 0.5 ? rgb(0x1a0c05, 0.10 + rand() * 0.18) : rgb(0x6b4128, 0.06 + rand() * 0.10))
    ctx.setLineWidth(1 + rand() * 4)
    ctx.move(to: CGPoint(x: x, y: y))
    ctx.addCurve(to: CGPoint(x: x + len, y: y + (rand() - 0.5) * 10),
                 control1: CGPoint(x: x + len / 3, y: y + (rand() - 0.5) * 14),
                 control2: CGPoint(x: x + 2 * len / 3, y: y + (rand() - 0.5) * 14))
    ctx.strokePath()
}
ctx.restoreGState()

// Strings run along x; frets cross them along y.
let strings: [(y: CGFloat, width: CGFloat, wound: Bool)] = [
    (130, 12, false), (390, 17, false), (650, 24, true), (910, 31, true),
]
let frets: [CGFloat] = [220, 860]

// Pearl inlay between the frets, between the middle strings.
let inlay = CGRect(x: 430 - 82, y: 520 - 82, width: 164, height: 164)
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 6, color: rgb(0x000000, 0.6))
ctx.addEllipse(in: inlay)
ctx.clip()
linear([rgb(0xfbf6ec), rgb(0xd9e6ee), rgb(0xf1dfe8), rgb(0xe9f2e2), rgb(0xcfc6bb)],
       [0, 0.3, 0.55, 0.8, 1], from: CGPoint(x: inlay.minX, y: inlay.maxY), to: CGPoint(x: inlay.maxX, y: inlay.minY))
ctx.restoreGState()

// Frets: nickel wire with a bright crown.
for x in frets {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 14, height: -6), blur: 18, color: rgb(0x000000, 0.65))
    ctx.setFillColor(rgb(0x8d9196))
    ctx.fill(CGRect(x: x - 22, y: -400, width: 44, height: 1824))
    ctx.restoreGState()
    ctx.saveGState()
    ctx.clip(to: CGRect(x: x - 22, y: -400, width: 44, height: 1824))
    linear([rgb(0x5d6166), rgb(0xc9cdd2), rgb(0xffffff), rgb(0xaeb3b9), rgb(0x55595e)],
           [0, 0.3, 0.45, 0.65, 1], from: CGPoint(x: x - 22, y: 0), to: CGPoint(x: x + 22, y: 0))
    ctx.restoreGState()
}

// Strings, with shadows on the board and frets.
for s in strings {
    let r = CGRect(x: -400, y: s.y - s.width / 2, width: 1824, height: s.width)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 10, height: -22), blur: 14, color: rgb(0x000000, 0.7))
    ctx.setFillColor(rgb(0x808080))
    ctx.fill(r)
    ctx.restoreGState()
    ctx.saveGState()
    ctx.clip(to: r)
    if s.wound {
        linear([rgb(0x6e4a1e), rgb(0xd9a55a), rgb(0xfff0c8), rgb(0xb98336), rgb(0x553712)],
               [0, 0.3, 0.45, 0.7, 1], from: CGPoint(x: 0, y: r.minY), to: CGPoint(x: 0, y: r.maxY))
        ctx.setStrokeColor(rgb(0x3d2508, 0.45))
        ctx.setLineWidth(2)
        var x: CGFloat = -400
        while x < 1424 {       // the winding
            ctx.move(to: CGPoint(x: x, y: r.minY))
            ctx.addLine(to: CGPoint(x: x + s.width * 0.45, y: r.maxY))
            x += 6
        }
        ctx.strokePath()
    } else {
        linear([rgb(0x6a6f75), rgb(0xe8ebee), rgb(0xffffff), rgb(0x9da2a8), rgb(0x4d5156)],
               [0, 0.35, 0.5, 0.7, 1], from: CGPoint(x: 0, y: r.minY), to: CGPoint(x: 0, y: r.maxY))
    }
    ctx.restoreGState()
}

// The note being played: the app's chord orange, on the third string, just behind the fret.
let dot = CGRect(x: 730 - 92, y: 650 - 92, width: 184, height: 184)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 10, height: -16), blur: 26, color: rgb(0x000000, 0.6))
ctx.setFillColor(rgb(0xff9500))
ctx.fillEllipse(in: dot)
ctx.restoreGState()
ctx.saveGState()
ctx.addEllipse(in: dot)
ctx.clip()
let rg = CGGradient(colorsSpace: cs, colors: [rgb(0xffc266), rgb(0xff9500), rgb(0xe06a00)] as CFArray,
                    locations: [0, 0.55, 1])!
ctx.drawRadialGradient(rg, startCenter: CGPoint(x: dot.midX - 40, y: dot.midY + 40), startRadius: 0,
                       endCenter: CGPoint(x: dot.midX, y: dot.midY), endRadius: 100, options: [.drawsAfterEndLocation])
ctx.restoreGState()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print(out)
