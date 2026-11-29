import SwiftUI
import ChordyCore

/// Every chord in the song, in the order they first come up, as small
/// charts for reference. The fewer strings, the more fit across.
struct ChordCards: View {
    /// Chord names as shown (transposed).
    let names: [String]
    let open: (String) -> Void
    private let settings = InstrumentSettings.shared

    var body: some View {
        let strings = settings.tuning.count
        let minWidth = max(44, CGFloat(strings - 1) * 8 + 20)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 6)], spacing: 6) {
            ForEach(names, id: \.self) { name in
                let chord = ChordTones.parse(name)
                VStack(spacing: 2) {
                    Text(name).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.6)
                    MiniChart(tuning: settings.tuning, voicing: chord.flatMap { settings.chart(for: $0) })
                        .frame(height: 62)
                }
                .padding(.horizontal, 4).padding(.top, 5).padding(.bottom, 4)
                .frame(maxWidth: .infinity)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topTrailing) {
                    if let chord, settings.isFavorite(chord) {
                        Image(systemName: "heart.fill").font(.system(size: 7))
                            .foregroundStyle(.red.opacity(0.55))
                            .padding(4)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { if chord != nil { open(name) } }
            }
        }
    }
}

/// A chord chart small enough to glance at: no finger numbers or tuning.
private struct MiniChart: View {
    let tuning: [Int]
    let voicing: Voicing?

    var body: some View {
        Canvas { ctx, size in
            let n = tuning.count
            guard n > 1 else { return }
            let frets = voicing?.frets ?? Array(repeating: nil, count: n)
            let fretted = frets.compactMap { $0 }.filter { $0 > 0 }
            let (first, count): (Int, Int) = {
                guard let lo = fretted.min(), let hi = fretted.max(), hi > 5 else { return (1, 5) }
                return (lo, max(5, hi - lo + 1))
            }()
            let marker: CGFloat = 9
            let gap = min(9, (size.width - 10) / CGFloat(n - 1))
            let left = (size.width - gap * CGFloat(n - 1)) / 2
            let elision: CGFloat = first > 1 ? 10 : 0
            let top = marker + 1 + elision
            let fretH = (size.height - top - 2) / CGFloat(count)
            let x = { (s: Int) in left + CGFloat(s) * gap }
            let y = { (f: Int) in top + (CGFloat(f - first) + 0.5) * fretH }
            let ink = Color.primary
            let dot = min(gap * 0.8, fretH * 0.8)

            for s in 0..<n {
                ctx.stroke(Path { $0.move(to: CGPoint(x: x(s), y: top - elision / 2)); $0.addLine(to: CGPoint(x: x(s), y: top + CGFloat(count) * fretH)) },
                           with: .color(ink.opacity(0.6)), lineWidth: 0.75)
            }
            for k in 0...count {
                let fy = top + CGFloat(k) * fretH
                let nut = k == 0 && first == 1
                ctx.stroke(Path { $0.move(to: CGPoint(x: x(0), y: fy)); $0.addLine(to: CGPoint(x: x(n - 1), y: fy)) },
                           with: .color(ink.opacity(nut ? 1 : 0.4)), lineWidth: nut ? 2.5 : 0.75)
            }
            if first > 1 {
                let zy = top - elision / 2
                ctx.stroke(zigzag(from: x(0) - 3, to: x(n - 1) + 3, y: zy, height: 4, step: 4),
                           with: .color(ink), lineWidth: 1)
                let badge = ctx.resolve(Text("\(first)").font(.system(size: 8, weight: .bold)).foregroundStyle(.white))
                let w = max(badge.measure(in: size).width + 5, 11)
                ctx.fill(Path(roundedRect: CGRect(x: x(0) - w / 2, y: zy - 5.5, width: w, height: 11), cornerRadius: 5.5),
                         with: .color(Style.chordColor))
                ctx.draw(badge, at: CGPoint(x: x(0), y: zy))
            }
            guard voicing != nil else { return }
            for s in 0..<n {
                let mx = x(s), my = marker / 2
                switch frets[s] {
                case nil:
                    let r: CGFloat = 2.5
                    ctx.stroke(Path { p in
                        p.move(to: CGPoint(x: mx - r, y: my - r)); p.addLine(to: CGPoint(x: mx + r, y: my + r))
                        p.move(to: CGPoint(x: mx + r, y: my - r)); p.addLine(to: CGPoint(x: mx - r, y: my + r))
                    }, with: .color(.secondary), lineWidth: 1)
                case 0?:
                    ctx.stroke(Path(ellipseIn: CGRect(x: mx - 2.5, y: my - 2.5, width: 5, height: 5)), with: .color(ink), lineWidth: 0.9)
                default: break
                }
            }
            for b in voicing?.barres ?? [] {
                guard let span = voicing?.barreSpan(b) else { continue }
                let r = CGRect(x: x(span.lowerBound) - dot / 2, y: y(b) - dot / 2,
                               width: x(span.upperBound) - x(span.lowerBound) + dot, height: dot)
                ctx.fill(Path(roundedRect: r, cornerRadius: dot / 2), with: .color(ink))
            }
            for s in 0..<n {
                guard let f = frets[s], f > 0 else { continue }
                ctx.fill(Path(ellipseIn: CGRect(x: x(s) - dot / 2, y: y(f) - dot / 2, width: dot, height: dot)), with: .color(ink))
            }
        }
    }
}

/// A jagged line across the strings where a chart skips the frets above it.
func zigzag(from x0: CGFloat, to x1: CGFloat, y: CGFloat, height: CGFloat, step: CGFloat) -> Path {
    Path { p in
        let teeth = max(2, Int(((x1 - x0) / step).rounded()))
        let w = (x1 - x0) / CGFloat(teeth)
        p.move(to: CGPoint(x: x0, y: y))
        for i in 0..<teeth {
            p.addLine(to: CGPoint(x: x0 + (CGFloat(i) + 0.5) * w, y: y + (i.isMultiple(of: 2) ? -height : height) / 2))
            p.addLine(to: CGPoint(x: x0 + CGFloat(i + 1) * w, y: y))
        }
    }
}
