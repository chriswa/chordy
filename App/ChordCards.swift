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
        let minWidth = max(44, CGFloat(strings - 1) * 8 + 20) * Style.scale
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 6)], spacing: 6) {
            ForEach(names, id: \.self) { name in
                let chord = ChordTones.parse(name)
                VStack(spacing: 2) {
                    Text(name).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.6)
                    MiniChart(tuning: settings.tuning, voicing: chord.flatMap { settings.chart(for: $0) })
                        .frame(height: 62 * Style.scale)
                }
                .padding(.horizontal, 4).padding(.top, 5).padding(.bottom, 4)
                .frame(maxWidth: .infinity)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topTrailing) {
                    if let chord, settings.isFavorite(chord) {
                        Image(systemName: "heart.fill").font(.system(size: 9))
                            .foregroundStyle(.red.opacity(0.8))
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
            let gap = min(9 * Style.scale, (size.width - 10) / CGFloat(n - 1))
            let left = (size.width - gap * CGFloat(n - 1)) / 2
            let elision: CGFloat = first > 1 ? 15 : 0
            let top = marker + 1 + elision
            let fretH = (size.height - top - 2) / CGFloat(count)
            let x = { (s: Int) in left + CGFloat(s) * gap }
            let y = { (f: Int) in top + (CGFloat(f - first) + 0.5) * fretH }
            let ink = Color.primary
            let dot = min(gap * 0.8, fretH * 0.8)

            for s in 0..<n {
                ctx.stroke(Path { $0.move(to: CGPoint(x: x(s), y: top - elision + 2)); $0.addLine(to: CGPoint(x: x(s), y: top + CGFloat(count) * fretH)) },
                           with: .color(ink.opacity(0.6)), lineWidth: 0.75)
            }
            // Past the break, the first fret has no line of its own above it.
            for k in (first > 1 ? 1 : 0)...count {
                let fy = top + CGFloat(k) * fretH
                let nut = k == 0 && first == 1
                ctx.stroke(Path { $0.move(to: CGPoint(x: x(0), y: fy)); $0.addLine(to: CGPoint(x: x(n - 1), y: fy)) },
                           with: .color(ink.opacity(nut ? 1 : 0.4)), lineWidth: nut ? 2.5 : 0.75)
            }
            if first > 1 {
                let zy = top - elision + 2
                ctx.stroke(zigzag(from: x(0) - 3, to: x(n - 1) + 3, y: zy, height: 4, step: 4),
                           with: .color(ink), lineWidth: 1)
                // The fret number, centered under the break.
                let badge = ctx.resolve(Text("\(first)").font(.system(size: 8, weight: .bold)).foregroundStyle(Color(.systemBackground)))
                let w = max(badge.measure(in: size).width + 5, 11), mid = (x(0) + x(n - 1)) / 2, by = zy + 8
                ctx.fill(Path(roundedRect: CGRect(x: mid - w / 2, y: by - 5, width: w, height: 10), cornerRadius: 5),
                         with: .color(Style.chordColor))
                ctx.draw(badge, at: CGPoint(x: mid, y: by))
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

/// The roots and kinds of chord the explorer steps through.
enum ChordExplorer {
    static let roots = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    static let types: [(suffix: String, label: String)] = [
        ("", "major"), ("m", "minor"), ("7", "7"), ("maj7", "maj7"), ("m7", "m7"),
        ("sus2", "sus2"), ("sus4", "sus4"), ("7sus4", "7sus4"), ("add9", "add9"), ("madd9", "m add9"),
        ("6", "6"), ("m6", "m6"), ("9", "9"), ("maj9", "maj9"), ("m9", "m9"), ("11", "11"), ("13", "13"),
        ("dim", "dim"), ("dim7", "dim7"), ("m7b5", "m7♭5"), ("aug", "aug"), ("7#9", "7♯9"), ("5", "5"),
    ]

    /// A chord name's root (`Bb`) and the rest (`m7/F`).
    static func split(_ name: String) -> (root: String, suffix: String) {
        var root = String(name.prefix(1))
        let rest = name.dropFirst()
        if let c = rest.first, "#b♯♭".contains(c) { root.append(c) }
        return (root, String(name.dropFirst(root.count)))
    }

    /// A name for a chord saved only by its key, if it's one the explorer has.
    static func name(forKey key: String) -> String? {
        for root in roots { for type in types where ChordTones.parse(root + type.suffix)?.key == key { return root + type.suffix } }
        return nil
    }
}

/// Your favorite chords, and the way into the chord explorer.
struct ChordListView: View {
    private let settings = InstrumentSettings.shared
    @State private var open: String?
    @State private var editCustom = false
    @State private var discarding: InstrumentSettings.Kind?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .trailing, spacing: 8) {
                    Picker("Instrument", selection: Binding(get: { settings.kind }, set: { k in
                        if !settings.select(k) { discarding = k }
                    })) {
                        Text("Guitar").tag(InstrumentSettings.Kind.guitar)
                        Text("Ukulele").tag(InstrumentSettings.Kind.ukulele)
                        Text("Custom").tag(InstrumentSettings.Kind.custom)
                    }
                    .pickerStyle(.segmented)
                    // The tuning is set up on a chord's page. Always laid out,
                    // so nothing below moves when it shows.
                    Button("Edit custom", systemImage: "slider.horizontal.3") { editCustom = true; open = "C" }
                        .font(.subheadline)
                        .opacity(settings.kind == .custom ? 1 : 0)
                        .disabled(settings.kind != .custom)
                }
                Button { editCustom = false; open = "C" } label: {
                    Label("Explore chords", systemImage: "music.note.list")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(Style.chordColor)
                .foregroundStyle(Color(.systemBackground))   // white on mint is hard to read
                Text("Favorites").font(.title3.bold())
                // Each instrument's list is its own view, and switching
                // swaps it at once: no morphing from one list to the other.
                Group {
                    if settings.favoriteNames.isEmpty {
                        Text("Tap ♡ on any chord to keep it here, from a song or the explorer.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        ChordCards(names: settings.favoriteNames) { editCustom = false; open = $0 }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .id(settings.kind)
                .transaction { $0.animation = nil }
            }
            .padding(16)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Chords")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $open) { ChordView(name: $0, explore: true, editing: editCustom) }
        .confirmationDialog("Discard your custom instrument?",
                            isPresented: Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } }),
                            titleVisibility: .visible, presenting: discarding) { kind in
            Button("Discard and use \(kind == .guitar ? "guitar" : "ukulele")", role: .destructive) {
                _ = settings.select(kind, discard: true)
            }
        } message: { _ in
            Text("Its tuning and its favorite chords will be lost.")
        }
        #if DEBUG
        .onAppear {   // `-chords -explore Am`: the explorer, for screenshots.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-explore"), i + 1 < args.count { open = args[i + 1] }
        }
        #endif
    }
}

/// A little fretboard with a couple of dots, for the chord list button.
struct FretboardIcon: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let xs = (0..<4).map { 3 + CGFloat($0) * (w - 6) / 3 }
            for x in xs { ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 3)); $0.addLine(to: CGPoint(x: x, y: h - 1)) }, with: .foreground, lineWidth: 1.2) }
            ctx.stroke(Path { $0.move(to: CGPoint(x: xs[0], y: 3)); $0.addLine(to: CGPoint(x: xs[3], y: 3)) }, with: .foreground, lineWidth: 2.5)
            for k in 1...2 {
                let y = 3 + CGFloat(k) * (h - 4) / 3
                ctx.stroke(Path { $0.move(to: CGPoint(x: xs[0], y: y)); $0.addLine(to: CGPoint(x: xs[3], y: y)) }, with: .foreground, lineWidth: 1)
            }
            let r: CGFloat = 2.6
            for (s, f) in [(1, 0), (3, 1)] {
                let y = 3 + (CGFloat(f) + 0.5) * (h - 4) / 3
                ctx.fill(Path(ellipseIn: CGRect(x: xs[s] - r, y: y - r, width: 2 * r, height: 2 * r)), with: .foreground)
            }
        }
        .frame(width: 20, height: 20)
    }
}
