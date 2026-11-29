import SwiftUI
import ChordyCore

/// How to play one chord: a chord chart for guitar, ukulele or an
/// instrument of your own, either from the chord book or built note by note.
///
/// From a song it shows that song's chord. Opened from the chord list it's
/// an explorer: step the root and pick the kind of chord.
struct ChordView: View {
    @State private var name: String
    let explore: Bool
    private var chord: ChordTones? { ChordTones.parse(name) }
    private let settings = InstrumentSettings.shared
    @State private var editing = false
    @State private var discarding: InstrumentSettings.Kind?

    init(name: String, explore: Bool = false) {
        _name = State(initialValue: name)
        self.explore = explore
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if explore {
                    HStack {
                        Button { stepRoot(-1) } label: { Image(systemName: "chevron.left").font(.title2.bold()).frame(width: 48, height: 64) }
                        Spacer(minLength: 0)
                        title
                        Spacer(minLength: 0)
                        Button { stepRoot(1) } label: { Image(systemName: "chevron.right").font(.title2.bold()).frame(width: 48, height: 64) }
                    }
                    typePicker
                } else {
                    title
                }
                if let chord { toneList(chord) }
                Picker("Instrument", selection: Binding(get: { settings.kind }, set: { choose($0) })) {
                    Text("Guitar").tag(InstrumentSettings.Kind.guitar)
                    Text("Ukulele").tag(InstrumentSettings.Kind.ukulele)
                    Text("Custom").tag(InstrumentSettings.Kind.custom)
                }
                .pickerStyle(.segmented)
                Picker("Fingering", selection: Binding(get: { chord.map { settings.choice(for: $0).mode } ?? .recommended },
                                                       set: { m in chord.map { var c = settings.choice(for: $0); c.mode = m; settings.setChoice(c, for: $0) } })) {
                    Text(settings.book == nil ? "Suggested" : "Recommended").tag(InstrumentSettings.Mode.recommended)
                    Text("Custom").tag(InstrumentSettings.Mode.custom)
                }
                .pickerStyle(.segmented)
                if editing {
                    editBar.transition(.move(edge: .top).combined(with: .opacity))
                }
                if let chord {
                    content(chord)
                } else {
                    ContentUnavailableView("Not a chord I know", systemImage: "questionmark")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let chord {
                ToolbarItem(placement: .topBarTrailing) {
                    let loved = settings.isFavorite(chord)
                    Button { settings.toggleFavorite(chord, name: name) } label: {
                        Image(systemName: loved ? "heart.fill" : "heart")
                            .foregroundStyle(loved ? Color.red : Color.red.opacity(0.45))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .sensoryFeedback(.impact(weight: .light), trigger: loved)
                    .accessibilityLabel(loved ? "Favorite" : "Not a favorite")
                }
            }
            if settings.kind == .custom && !editing {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { withAnimation(.spring(duration: 0.35)) { editing = true } }
                }
            }
        }
        .confirmationDialog("Discard your custom instrument?",
                            isPresented: Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } }),
                            titleVisibility: .visible, presenting: discarding) { kind in
            Button("Discard and use \(kind == .guitar ? "guitar" : "ukulele")", role: .destructive) {
                choose(kind, discard: true)
            }
        } message: { _ in
            Text("Its tuning will be lost. Fingerings you built on it come back if you set it up the same way again.")
        }
        #if DEBUG
        // `-fingering custom`, `-instrument ukulele`, `-editing`, `-variation 2`, `-frets x,3,2,0,x,x`, `-favorite`: for screenshots.
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            func arg(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
            if let m = arg("-fingering").flatMap(InstrumentSettings.Mode.init), let chord {
                var c = settings.choice(for: chord); c.mode = m; settings.setChoice(c, for: chord)
            }
            if let k = arg("-instrument").flatMap(InstrumentSettings.Kind.init) { choose(k, discard: true) }
            if args.contains("-editing") { editing = true }
            if let v = arg("-variation").flatMap(Int.init), let chord { settings.setChoice(.init(variation: v), for: chord) }
            if args.contains("-favorite"), let chord, !settings.isFavorite(chord) { settings.toggleFavorite(chord, name: name) }
            if let f = arg("-frets"), let chord { settings.setFingering(f.split(separator: ",").map { Int($0) }, for: chord) }
        }
        #endif
    }

    private var title: some View {
        Text(name)
            .font(.system(size: 64, weight: .bold, design: .rounded))
            .foregroundStyle(Style.chordColor)
            .lineLimit(1).minimumScaleFactor(0.4)
            .contentTransition(.numericText())
    }

    // MARK: Exploring

    private var typePicker: some View {
        let current = ChordExplorer.split(name).suffix
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ChordExplorer.types, id: \.suffix) { type in
                        let on = type.suffix == current
                        Button {
                            withAnimation(.snappy(duration: 0.2)) { name = ChordExplorer.split(name).root + type.suffix }
                        } label: {
                            Text(type.label).font(.subheadline.weight(on ? .bold : .regular))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .foregroundStyle(on ? Color(.systemBackground) : .primary)
                                .background(on ? Style.chordColor : Color(.secondarySystemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(type.suffix)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
            .onAppear { proxy.scrollTo(current, anchor: .center) }
            .onChange(of: current) { withAnimation { proxy.scrollTo(current, anchor: .center) } }
        }
    }

    private func stepRoot(_ step: Int) {
        let (root, suffix) = ChordExplorer.split(name)
        let pc = ChordTones.parse(root)?.root ?? 0
        withAnimation(.snappy(duration: 0.2)) { name = ChordExplorer.roots[((pc + step) % 12 + 12) % 12] + suffix }
    }

    /// The notes in the chord, each under its role.
    private func toneList(_ chord: ChordTones) -> some View {
        HStack(spacing: 14) {
            ForEach(chord.tones, id: \.interval) { tone in
                VStack(spacing: 0) {
                    Text(tone.label).font(.caption.bold()).foregroundStyle(tone.interval == 0 ? Style.chordColor : .secondary)
                    Text(spell(tone, in: chord)).font(.headline)
                        .foregroundStyle(missing(chord).contains(tone.interval) ? Color.red : Color.primary)
                }
            }
        }
    }

    /// Chord tones your custom fingering doesn't play yet, while you're
    /// building one; none otherwise.
    private func missing(_ chord: ChordTones) -> Set<Int> {
        guard settings.choice(for: chord).mode == .custom else { return [] }
        return Set(chord.tones.map(\.interval)).subtracting(sounding(selection(chord), tuning: settings.tuning, chord: chord))
    }

    /// A tone's note name spelled from the root's letter, so Cm has E♭ and
    /// D has F♯: a third is two letters up, a fifth four, and so on.
    private func spell(_ tone: ChordTones.Tone, in chord: ChordTones) -> String {
        let letters = Array("CDEFGAB"), naturals = [0, 2, 4, 5, 7, 9, 11]
        guard let first = name.first, let r = letters.firstIndex(of: first) else { return Tuning.name(chord.root + tone.interval) }
        let degree = tone.label.filter(\.isNumber)
        let steps = ["": 0, "2": 1, "9": 1, "3": 2, "4": 3, "11": 3, "5": 4, "6": 5, "13": 5, "7": 6][degree] ?? 0
        let letter = (r + steps) % 7
        let off = ((chord.root + tone.interval - naturals[letter]) % 12 + 18) % 12 - 6
        guard abs(off) <= 2 else { return Tuning.name(chord.root + tone.interval) }
        return String(letters[letter]) + (off < 0 ? String(repeating: "♭", count: -off) : String(repeating: "♯", count: off))
    }

    // MARK: Fingerings

    @ViewBuilder
    private func content(_ chord: ChordTones) -> some View {
        let tuning = settings.tuning
        let choice = settings.choice(for: chord)
        switch choice.mode {
        case .recommended:
            let (shapes, fromBook) = settings.recommended(for: chord)
            if shapes.isEmpty {
                ContentUnavailableView("No way to play this", systemImage: "hand.raised",
                                       description: Text("Nothing within four frets has the notes this chord needs."))
            } else {
                let shown = min(choice.variation, shapes.count - 1)
                FretboardView(tuning: tuning, chord: chord, content: .shape(shapes[shown]),
                              editing: editing, onTune: tune)
                if shapes.count > 1 {
                    HStack(spacing: 20) {
                        Button { settings.setChoice(.init(variation: shown - 1), for: chord) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 36) }
                            .disabled(shown == 0)
                        Text("\(shown + 1) of \(shapes.count)").font(.subheadline.monospacedDigit())
                        Button { settings.setChoice(.init(variation: shown + 1), for: chord) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 36) }
                            .disabled(shown == shapes.count - 1)
                    }
                }
                if !fromBook {
                    Text(settings.book == nil ? "Worked out for your tuning." : "Not in the chord book, so these are worked out.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        case .custom:
            let selected = selection(chord)
            FretboardView(tuning: tuning, chord: chord,
                          content: .build(selected: selected, toggle: { toggle(chord, string: $0, fret: $1) }),
                          editing: editing, onTune: tune)
            HStack {
                Text("Tap the notes to play. Strings with none aren't played.")
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button("Clear") { settings.setFingering([], for: chord) }
                    .disabled(selected.allSatisfy { $0 == nil })
            }
        }
    }

    private func selection(_ chord: ChordTones) -> [Int?] {
        let n = settings.tuning.count
        let saved = settings.fingering(for: chord) ?? []
        return saved.count == n ? saved : Array(repeating: nil, count: n)
    }

    /// One note per string: tapping another fret on a string moves it there.
    private func toggle(_ chord: ChordTones, string s: Int, fret: Int) {
        var frets = selection(chord)
        frets[s] = frets[s] == fret ? nil : fret
        settings.setFingering(frets, for: chord)
    }

    // MARK: Instrument

    private func choose(_ kind: InstrumentSettings.Kind, discard: Bool = false) {
        if kind == settings.kind {
            if kind == .custom, !editing { withAnimation(.spring(duration: 0.35)) { editing = true } }
            return
        }
        if kind == .custom {
            settings.customTuning = settings.customTuning ?? settings.tuning
            settings.kind = .custom
            withAnimation(.spring(duration: 0.35)) { editing = true }
            return
        }
        if settings.kind == .custom, !settings.customIsStandard, !discard {
            discarding = kind
            return
        }
        settings.customTuning = nil
        settings.kind = kind
        withAnimation(.spring(duration: 0.35)) { editing = false }
    }

    private var editBar: some View {
        let n = settings.tuning.count
        return HStack(spacing: 10) {
            Text("Strings").foregroundStyle(.secondary)
            Button { strings(-1) } label: { Image(systemName: "minus").frame(width: 20, height: 20) }
                .disabled(n <= 3)
            Text("\(n)").font(.body.monospacedDigit().bold()).frame(minWidth: 16)
            Button { strings(+1) } label: { Image(systemName: "plus").frame(width: 20, height: 20) }
                .disabled(n >= 8)
            Spacer()
            Button("Done") { withAnimation(.spring(duration: 0.35)) { editing = false } }
                .buttonStyle(.borderedProminent)
        }
        .buttonStyle(.bordered)
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    /// Strings come and go on the bass side; a new one is a fourth below.
    private func strings(_ delta: Int) {
        var t = settings.tuning
        if delta > 0 { t.insert(max(24, t[0] - 5), at: 0) } else if t.count > 3 { t.removeFirst() }
        settings.customTuning = t
    }

    private func tune(_ string: Int, _ delta: Int) {
        var t = settings.tuning
        t[string] = min(max(t[string] + delta, 24), 96)
        settings.customTuning = t
    }
}

/// Worked-out voicings, remembered: the search takes a moment on many strings.
@MainActor enum Suggestions {
    static var cache: [String: [Voicing]] = [:]

    static func voicings(_ chord: ChordTones, tuning: [Int]) -> [Voicing] {
        let key = tuning.map(String.init).joined(separator: ",") + "|" + chord.key
        if let v = cache[key] { return v }
        let v = VoicingFinder.voicings(for: chord, tuning: tuning)
        cache[key] = v
        return v
    }
}

/// A chord chart: strings run down, low string on the left, frets across.
/// Shows one shape, or every chord tone on the first twelve frets to build
/// your own. In edit mode each string gets a tuning control above it.
struct FretboardView: View {
    enum Content {
        case shape(Voicing)
        case build(selected: [Int?], toggle: (Int, Int) -> Void)
    }

    let tuning: [Int]
    let chord: ChordTones
    let content: Content
    let editing: Bool
    let onTune: (Int, Int) -> Void

    private let fretHeight: CGFloat = 46
    private let tuneHeight: CGFloat = 108
    private let markerHeight: CGFloat = 28
    private let openHeight: CGFloat = 46
    private let namesHeight: CGFloat = 28

    private var n: Int { tuning.count }
    private var building: Bool { if case .build = content { true } else { false } }

    /// The first fret drawn, and how many.
    private var window: (first: Int, count: Int) {
        guard case .shape(let v) = content else { return (1, 12) }
        let fretted = v.frets.compactMap { $0 }.filter { $0 > 0 }
        guard let lo = fretted.min(), let hi = fretted.max(), hi > 5 else { return (1, 5) }
        return (lo, max(5, hi - lo + 1))
    }

    /// Room for the jagged break when the chart starts up the neck.
    /// The break's own strip: the zigzag at its top, the fret badge under
    /// it, and no fret line below, so the strip belongs to the first fret.
    private var elision: CGFloat { window.first > 1 ? 54 : 0 }
    private var zigzagY: CGFloat { nutY - elision + 7 }
    private var nutY: CGFloat { markerHeight + (building ? openHeight : 0) + elision }
    private var boardHeight: CGFloat { nutY + CGFloat(window.count) * fretHeight + namesHeight }

    var body: some View {
        GeometryReader { g in
            let gap = min(56, (g.size.width - 72) / CGFloat(max(n - 1, 1)))
            let left = (g.size.width - gap * CGFloat(n - 1)) / 2
            let x = { (s: Int) in left + CGFloat(s) * gap }
            VStack(spacing: 0) {
                if editing {
                    tuningControls(x: x)
                        .frame(width: g.size.width, height: tuneHeight)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                board(x: x, gap: gap)
                    .frame(width: g.size.width, height: boardHeight)
            }
        }
        .frame(height: boardHeight + (editing ? tuneHeight : 0))
    }

    private func tuningControls(x: @escaping (Int) -> CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<n, id: \.self) { s in
                VStack(spacing: 4) {
                    Button { onTune(s, 1) } label: { Image(systemName: "chevron.up").frame(width: 22, height: 22) }
                    Text(Tuning.name(tuning[s])).font(.headline).frame(height: 24)
                    Button { onTune(s, -1) } label: { Image(systemName: "chevron.down").frame(width: 22, height: 22) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .position(x: x(s), y: tuneHeight / 2)
            }
        }
    }

    private func board(x: @escaping (Int) -> CGFloat, gap: CGFloat) -> some View {
        let (first, count) = window
        let y = { (fret: Int) in nutY + (CGFloat(fret - first) + 0.5) * fretHeight }
        let dot = min(gap * 0.72, 32)
        return ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                let bottom = nutY + CGFloat(count) * fretHeight
                for s in 0..<n {
                    var p = Path()
                    p.move(to: CGPoint(x: x(s), y: elision > 0 ? zigzagY : nutY))
                    p.addLine(to: CGPoint(x: x(s), y: bottom))
                    // Lower strings are drawn thicker.
                    ctx.stroke(p, with: .color(.primary.opacity(0.7)),
                               lineWidth: 1 + CGFloat(max(0, 64 - tuning[s])) / 24)
                }
                for k in (first > 1 ? 1 : 0)...count {
                    var p = Path()
                    let fy = nutY + CGFloat(k) * fretHeight
                    p.move(to: CGPoint(x: x(0), y: fy))
                    p.addLine(to: CGPoint(x: x(n - 1), y: fy))
                    let nut = k == 0 && first == 1
                    ctx.stroke(p, with: .color(.primary.opacity(nut ? 1 : 0.45)), lineWidth: nut ? 5 : 1)
                }
                if first > 1 {
                    ctx.stroke(zigzag(from: x(0) - 10, to: x(n - 1) + 10, y: zigzagY, height: 10, step: 9),
                               with: .color(.primary), style: StrokeStyle(lineWidth: 2, lineJoin: .miter))
                }
            }

            // Fret numbers down the left.
            if building {
                ForEach(1...count, id: \.self) { f in
                    Text("\(f)").font(.caption2.monospacedDigit())
                        .foregroundStyle([3, 5, 7, 9, 12].contains(f) ? .secondary : .tertiary)
                        .position(x: x(0) - 24, y: y(f))
                }
            } else if first > 1 {
                // On the break: the fret just below it.
                Text("fret \(first)").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: min(gap * 0.72, 32))
                    .background(Style.chordColor, in: Capsule())
                    .fixedSize()
                    .position(x: (x(0) + x(n - 1)) / 2, y: zigzagY + 25)
            }

            switch content {
            case .shape(let v):
                shapeMarks(v, x: x, y: y, dot: dot)
            case .build(let selected, let toggle):
                buildMarks(selected, toggle: toggle, x: x, y: y, dot: dot, count: count)
            }

            // Open-string names along the bottom.
            ForEach(0..<n, id: \.self) { s in
                Text(Tuning.name(tuning[s])).font(.caption).foregroundStyle(.secondary)
                    .position(x: x(s), y: boardHeight - namesHeight / 2)
            }
        }
    }

    @ViewBuilder
    private func shapeMarks(_ v: Voicing, x: @escaping (Int) -> CGFloat, y: @escaping (Int) -> CGFloat, dot: CGFloat) -> some View {
        ForEach(0..<n, id: \.self) { s in
            Group {
                switch v.frets[safe: s] ?? nil {
                case nil: Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                case 0?: Circle().stroke(Color.primary, lineWidth: 1.5).frame(width: 13, height: 13)
                default: EmptyView()
                }
            }
            .position(x: x(s), y: markerHeight / 2)
        }
        ForEach(v.barres, id: \.self) { b in
            if let span = v.barreSpan(b) {
                Capsule().fill(Color.primary)
                    .frame(width: x(span.upperBound) - x(span.lowerBound) + dot, height: dot)
                    .position(x: (x(span.lowerBound) + x(span.upperBound)) / 2, y: y(b))
            }
        }
        ForEach(0..<n, id: \.self) { s in
            if let f = v.frets[safe: s] ?? nil, f > 0 {
                let finger = v.fingers[safe: s] ?? 0
                Circle().fill(Color.primary)
                    .frame(width: dot, height: dot)
                    .overlay {
                        if finger > 0 {
                            Text("\(finger)").font(.system(size: 14, weight: .bold)).foregroundStyle(Color(.systemBackground))
                        }
                    }
                    .position(x: x(s), y: y(f))
            }
        }
    }

    @ViewBuilder
    private func buildMarks(_ selected: [Int?], toggle: @escaping (Int, Int) -> Void,
                            x: @escaping (Int) -> CGFloat, y: @escaping (Int) -> CGFloat,
                            dot: CGFloat, count: Int) -> some View {
        ForEach(0..<n, id: \.self) { s in
            if selected[safe: s] ?? nil == nil {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                    .position(x: x(s), y: markerHeight / 2)
            }
        }
        let played = sounding(selected, tuning: tuning, chord: chord)
        ForEach(0..<n, id: \.self) { s in
            ForEach(0...count, id: \.self) { f in
                if let tone = chord.tone(atPitchClass: tuning[s] + f) {
                    ToneButton(label: tone.label, isRoot: tone.interval == 0,
                               selected: selected[safe: s] == f, missing: !played.contains(tone.interval),
                               size: dot) { toggle(s, f) }
                        .position(x: x(s), y: f == 0 ? markerHeight + openHeight / 2 : y(f))
                }
            }
        }
    }
}

/// The chord's intervals a fingering plays.
func sounding(_ frets: [Int?], tuning: [Int], chord: ChordTones) -> Set<Int> {
    Set(zip(frets, tuning).compactMap { f, open in f.map { ((open + $0 - chord.root) % 12 + 12) % 12 } })
}

/// A chord tone you can put a finger on. Unselected it blends into the
/// page, but stands out with a bright ring while the chord has none of
/// that note yet; selected it inverts, so a finished chord reads like a chart.
private struct ToneButton: View {
    let label: String
    let isRoot: Bool
    let selected: Bool
    let missing: Bool
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Text(label)
            .font(.system(size: label.count > 1 ? 12 : 14, weight: .bold))
            .foregroundStyle(selected ? Color(.systemBackground) : isRoot ? Style.chordColor : missing ? .primary : .secondary)
            .frame(width: size, height: size)
            .background(Circle().fill(selected ? Color.primary : Color(.systemBackground)))
            .overlay(Circle().stroke(selected ? .clear : missing ? Color.primary : Color.secondary.opacity(0.4),
                                     lineWidth: missing ? 1.5 : 1))
            .contentShape(Circle().inset(by: -6))
            .onTapGesture(perform: action)
            .animation(.easeOut(duration: 0.15), value: selected)
            .animation(.easeOut(duration: 0.15), value: missing)
            .sensoryFeedback(.selection, trigger: selected)
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
