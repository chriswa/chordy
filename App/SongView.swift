import SwiftUI
import ChordyCore

struct SongView: View {
    let song: Song

    @State private var engine: FollowEngine
    @State private var position = -1
    @State private var anchor = 0
    /// End of the words the follower can reach, shown faintly while tuning.
    @State private var reach = 0
    @State private var generation = 0
    @State private var heard = HeardText()
    @State private var inputs: AsyncStream<(String, Bool, TimeInterval)>.Continuation?
    /// Semitones up (or down), −11…11.
    @State private var shift: Int
    /// The bar shows the key controls in place of what was heard.
    @State private var transposing = false
    /// A short note over the key controls, when the heart has nowhere to go.
    @State private var toast: String?
    @State private var toastHeight: CGFloat = 36
    @State private var listener = SpeechListener()
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var geometry = SongGeometry()
    @State private var userScrolling = false
    @State private var simulation: Task<Void, Never>?
    @State private var log: SessionLog?
    @State private var ticker = FrameTicker()
    @State private var ripples: [Ripple] = []
    /// The bottom safe area (the home indicator), for the controls bar.
    @State private var bottomInset: CGFloat = 0
    /// The chord whose fingering page is open.
    @State private var openChord: String?
    #if DEBUG
    @MainActor private static var debugArgsUsed = false
    #endif
    @Environment(\.scenePhase) private var scenePhase
    /// Start listening as soon as a song opens (the song list's menu).
    @AppStorage("autoListen") private var autoListen = true
    /// Listening was on when the song was last covered or backgrounded.
    @State private var resume = false

    init(song: Song) {
        self.song = song
        _engine = State(initialValue: FollowEngine(song: song))
        let s = SongPrefs.semitones(fifths: SongPrefs.shared.fifths(song.id))
        _shift = State(initialValue: s > 6 ? s - 12 : s)
    }

    private var transpose: Int { (shift % 12 + 12) % 12 }
    private var flats: Bool { Chord.prefersFlats(firstChord: song.firstChord, transposedBy: transpose) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                ForEach(Array(song.lines.enumerated()), id: \.offset) { i, line in
                    lineView(i, line)
                }
                // Room for the last lines to scroll up to the middle.
                Color.clear.containerRelativeFrame(.vertical) { h, _ in h * 0.5 }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .coordinateSpace(.named("song"))
            .background(ScrollViewFinder { geometry.scrollView = $0 })
            .overlay(alignment: .topLeading) {
                ForEach(ripples) { RippleView(ripple: $0) }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .named("song")) { tapped($0) }
        }
        .scrollPosition($scroll)
        .onScrollGeometryChange(for: [CGFloat].self) { g in
            [g.contentOffset.y + g.contentInsets.top,
             g.containerSize.height,   // already excludes the insets
             g.contentSize.height, g.contentInsets.top, g.contentSize.width]
        } action: { _, v in
            geometry.visibleTop = v[0]; geometry.visibleHeight = v[1]; geometry.contentHeight = v[2]; geometry.insetTop = v[3]; geometry.contentWidth = v[4]
            if userScrolling { followFromScroll() }
        }
        .onScrollPhaseChange { _, phase in
            switch phase {
            case .tracking, .interacting, .decelerating:
                userScrolling = true
            case .idle:
                if userScrolling {
                    userScrolling = false
                    followFromScroll()
                    // Logged once where the scroll settles, not every row it passed.
                    log?.log("anchor", ["reason": "scroll", "word": position + 1, "visibleTop": Double(geometry.visibleTop)])
                }
            default: break
            }
        }
        .safeAreaInset(edge: .bottom) { controls }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
        .navigationTitle(song.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { menu }
        .navigationDestination(item: $openChord) { ChordView(name: $0) }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            ticker.onFrame = { scrollTick($0) }
            ticker.start()
            // Coming back from a chord keeps the same session log.
            if log == nil { log = SessionLog(songID: song.id) }
            log?.log("open", ["song": song.id, "words": song.words.count, "shift": shift,
                              "voiceIsolation": listener.voiceIsolation,
                              "build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String])
            startFollowing()
            listener.onResult = { text, isFinal in receive(text, isFinal: isFinal) }
            #if DEBUG
            // `-tap x,y` taps the song at a content point; `-chord C` opens a chord.
            let args = ProcessInfo.processInfo.arguments
            if !Self.debugArgsUsed, let i = args.firstIndex(of: "-tap"), i + 1 < args.count {
                let xy = args[i + 1].split(separator: ",").compactMap { Double($0) }
                Task { try? await Task.sleep(for: .seconds(1)); tapped(CGPoint(x: xy[0], y: xy[1])) }
            }
            if !Self.debugArgsUsed, let i = args.firstIndex(of: "-chord"), i + 1 < args.count { openChord = args[i + 1] }
            Self.debugArgsUsed = true
            if args.contains("-keys") { transposing = true }   // key controls open
            if args.contains("-toast") { Task { try? await Task.sleep(for: .seconds(1)); favoriteKey() } }
            if args.contains("-simulate") { toggleSimulation(); return }
            #endif
            // Listen straight away if that's the setting, or if it was
            // listening before a chord's page covered the song.
            if autoListen || resume { startListening() }
        }
        .onDisappear {
            resume = listener.state != .off
            UIApplication.shared.isIdleTimerDisabled = false
            ticker.stop()
            log?.log("close", ["position": position])
            simulation?.cancel()
            listener.stop()
            inputs?.finish()
            inputs = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { if resume, listener.state == .off, simulation == nil { startListening() } }
            else if phase == .background { resume = listener.state != .off; listener.stop() }
        }
        .onChange(of: shift) { _, s in
            // Saved as steps around the circle of fifths, as earlier builds
            // did: 7 × 7 ≡ 1 (mod 12), so 7s steps is s semitones.
            let k = ((7 * s) % 12 + 12) % 12
            SongPrefs.shared.setFifths(k > 6 ? k - 12 : k, song.id)
            log?.log("shift", ["value": s])
        }
        .onChange(of: listener.state) { _, state in log?.log("listener", ["state": "\(state)"]) }
        .onChange(of: scenePhase) { _, phase in log?.log("scene", ["phase": "\(phase)"]) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
            if let capo = song.capo { Text("Capo \(capo)").font(.subheadline.bold()).foregroundStyle(Style.chordColor) }
            ChordCards(names: chordNames) { openChord = $0 }
                .padding(.top, 8)
        }
        .padding(.bottom, 8)
    }

    /// The heart button: moves to the next favorite-friendly key, or says
    /// why it can't.
    private func favoriteKey() {
        let keys = ChordTones.favoriteKeys(songChords) { InstrumentSettings.shared.isFavorite($0) }
        guard keys.count < 12 else {
            shift = 0
            show("None of your favorite chords are in this song, in any key")
            return
        }
        let next = nextFavoriteKey()
        guard next != shift else { show("This key already suits your favorite chords best"); return }
        shift = next
        let n = (keys.firstIndex(of: next) ?? 0) + 1
        show(keys.count == 1 ? "The best key for your favorite chords" : "Best key \(n) of \(keys.count)")
    }

    private var songChords: [ChordTones] {
        var chords: [ChordTones] = []
        for line in song.lines {
            guard case .lyrics(let l) = line else { continue }
            for unit in l.units { for part in unit.parts { if let c = part.chord.flatMap(ChordTones.parse) { chords.append(c) } } }
        }
        return chords
    }

    private func show(_ message: String) {
        withAnimation(.easeOut(duration: 0.2)) { toast = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            if toast == message { withAnimation(.easeIn(duration: 0.3)) { toast = nil } }
        }
    }

    /// The next key (from the original, upward) where the song has the
    /// fewest chords that aren't favorites. Again and again cycles through
    /// the keys that tie. With no favorites in any key, back to the original.
    private func nextFavoriteKey() -> Int {
        let settings = InstrumentSettings.shared
        let keys = ChordTones.favoriteKeys(songChords) { settings.isFavorite($0) }
        guard keys.count < 12 else { return 0 }
        let order = Array(0...6) + Array(-5...(-1))
        let now = order.firstIndex { ($0 + 12) % 12 == transpose } ?? 0
        // The first tying key after the current one, wrapping around.
        for i in 1...12 where keys.contains(order[(now + i) % 12]) { return order[(now + i) % 12] }
        return shift
    }

    /// The song's chords as shown, in the order they first come up.
    private var chordNames: [String] {
        var seen = Set<String>(), out: [String] = []
        for line in song.lines {
            guard case .lyrics(let l) = line else { continue }
            for unit in l.units { for part in unit.parts {
                guard let c = part.chord else { continue }
                let name = Chord.transpose(c, by: transpose, preferFlats: flats)
                if ChordTones.parse(name) != nil, seen.insert(name).inserted { out.append(name) }
            } }
        }
        return out
    }

    @ViewBuilder
    private func lineView(_ i: Int, _ line: SongLine) -> some View {
        switch line {
        case .section(let name):
            Text(name.uppercased())
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.top, 6).padding(.bottom, 2)
        case .blank:
            Color.clear.frame(height: 12)
        case .lyrics(let l):
            let range = l.wordRange
            LyricLineView(index: i, line: l, transpose: transpose, flats: flats,
                          sung: range.flatMap { sungRange(in: $0) },
                          current: range.flatMap { $0.contains(position) && position >= anchor ? position : nil },
                          reachable: range.flatMap { clip(position + 1, reach, to: $0) },
                          geometry: geometry)
                .equatable()
        }
    }

    /// The part of anchor...position on a line, so a line only re-renders
    /// when its own highlighting changes.
    private func sungRange(in r: Range<Int>) -> ClosedRange<Int>? {
        clip(anchor, position + 1, to: r)
    }

    /// Words from `start` up to `end` that are on a line with words `r`.
    private func clip(_ start: Int, _ end: Int, to r: Range<Int>) -> ClosedRange<Int>? {
        let lo = max(start, r.lowerBound), hi = min(end, r.upperBound) - 1
        return lo <= hi ? lo...hi : nil
    }

    // MARK: Chords

    /// A tap near a chord (within about four characters of it) opens its
    /// fingering. Either way a ripple shows the tap landed: on the chord, or
    /// where the finger was.
    private func tapped(_ point: CGPoint) {
        let reach: CGFloat = 36 * Style.scale
        let nearest = geometry.chords.values
            .filter { ChordTones.parse($0.name) != nil }
            .map { (chord: $0, distance: Self.distance(point, $0.frame)) }
            .min { $0.distance < $1.distance }
        guard let nearest, nearest.distance <= reach else {
            ripple(at: point)
            return
        }
        let frame = nearest.chord.frame
        ripple(at: CGPoint(x: frame.midX, y: frame.midY))
        log?.log("chord", ["name": nearest.chord.name])
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            openChord = nearest.chord.name
        }
    }

    private func ripple(at point: CGPoint) {
        let r = Ripple(point: point)
        ripples.append(r)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            ripples.removeAll { $0.id == r.id }
        }
    }

    private static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX), dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    // MARK: Following

    private func startListening() {
        let distinctive = Set(song.words.map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { $0.count >= 4 })
        listener.start(contextualStrings: Array(distinctive.prefix(100)))
    }

    /// Recognizer results go through one stream to the engine, in order;
    /// matching happens on the engine's actor and only the outcome comes
    /// back to the main thread.
    private func startFollowing() {
        let (stream, continuation) = AsyncStream<(String, Bool, TimeInterval)>.makeStream()
        inputs = continuation
        let engine = engine
        // The reach refills with time, not just with results, so poll it.
        Task { @MainActor in
            while inputs != nil, !Task.isCancelled {
                let r = await engine.reach(at: ProcessInfo.processInfo.systemUptime)
                if r != reach { reach = r }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        Task { @MainActor in
            for await (text, isFinal, time) in stream {
                apply(await engine.receive(text, isFinal: isFinal, at: time), text: text, isFinal: isFinal)
            }
        }
    }

    private func receive(_ text: String, isFinal: Bool) {
        inputs?.yield((text, isFinal, ProcessInfo.processInfo.systemUptime))
    }

    private func apply(_ u: FollowEngine.Update, text: String, isFinal: Bool) {
        let d = u.decision
        log?.log(isFinal ? "final" : "volatile", [
            "text": text, "from": u.from, "to": u.position, "anchor": u.anchor,
            "outcome": d.outcome, "best": d.best, "score": d.score.map { ($0 * 100).rounded() / 100 },
            "stay": d.stay.map { ($0 * 100).rounded() / 100 },
            "heldFor": d.heldSince.map { ((ProcessInfo.processInfo.systemUptime - $0) * 10).rounded() / 10 },
            "stale": u.generation != generation ? true : nil,
        ])
        guard u.generation == generation else { return }
        if u.moved {
            position = u.position
            anchor = u.anchor
        }
        heard.set(u.heard)
    }

    /// Listen from `word` on. `highlightFrom` marks the words from there up
    /// to `word` as already sung.
    private func followFrom(_ word: Int, highlightFrom: Int? = nil, reason: String) {
        if reason != "scroll" { log?.log("anchor", ["reason": reason, "word": word, "visibleTop": Double(geometry.visibleTop)]) }
        generation += 1
        let word = max(0, min(word, song.words.count))
        anchor = min(word, max(0, highlightFrom ?? word))
        position = word - 1
        heard.set([])
        let engine = engine, gen = generation
        Task { await engine.reset(to: word, highlightFrom: highlightFrom, generation: gen) }
    }

    /// While the user scrolls, the cursor follows the middle of the screen:
    /// everything above it counts as sung, a row at a time. Scrolled up to
    /// the top, it's back to the start of the song.
    private func followFromScroll() {
        let g = geometry
        let mid = g.visibleTop + g.visibleHeight * 0.5
        let next = g.visibleTop <= 4 ? 0
            : g.words.filter { $0.value.midY > mid }.map(\.key).min() ?? song.words.count
        guard next != position + 1 || anchor != 0 else { return }
        followFrom(next, highlightFrom: 0, reason: "scroll")
    }

    /// Called every frame. The scroll runs at the singing pace (how fast
    /// the last sung word has moved down the page over the last few
    /// seconds), plus a gentle pull toward the middle of the screen. So it
    /// holds a steady speed through a verse, and when the singing slows or
    /// stops it eases off gradually, overshooting above the middle rather
    /// than braking to land on it. The word's height is interpolated across
    /// its row by how far along the row it is, so progress within a line
    /// counts.
    private func scrollTick(_ dt: Double) {
        let g = geometry
        g.clock += dt
        guard let sv = g.scrollView, !userScrolling, !sv.isTracking, !sv.isDecelerating,
              position >= anchor, position >= 0, let frame = g.words[position] else {
            g.velocity = 0
            g.scrollY = nil
            g.trail = []
            return
        }
        let inset = sv.adjustedContentInset
        let height = sv.bounds.height - inset.top - inset.bottom
        // Keep our own sub-pixel position; contentOffset rounds to pixels,
        // which would stall a slow scroll.
        let top = g.scrollY ?? (sv.contentOffset.y + inset.top)
        let rowStep = frame.height * 2.2      // chord row + lyric row + spacing
        let along = min(max(frame.midX / max(sv.contentSize.width, 1), 0), 1)
        let y = Double(frame.midY + (along - 0.5) * rowStep)

        // Singing pace over the last `window` seconds. A move back (a new
        // anchor) starts the history over.
        let window = 6.0
        if let last = g.trail.last, y < last.y - 1 { g.trail = [] }
        if g.trail.last.map({ g.clock - $0.t >= 0.1 }) ?? true { g.trail.append((g.clock, y)) }
        while let first = g.trail.first, g.clock - first.t > window { g.trail.removeFirst() }
        let pace = g.trail.first.map { max(0, (y - $0.y) / max(g.clock - $0.t, 2)) } ?? 0

        let error = y - Double(top + height * 0.5)
        var wanted: Double
        if frame.minY < top {
            wanted = error * 1.5                         // off the top: scroll back to it
        } else {
            wanted = max(0, pace + 0.35 * error)         // never back up otherwise
        }
        wanted = min(max(wanted, -2500), 2500)
        g.velocity += (wanted - g.velocity) * min(1, dt * 1.5)
        guard abs(g.velocity) > 0.5 else { g.scrollY = nil; return }
        let maxTop = max(0, sv.contentSize.height - height)
        let next = min(max(0, top + CGFloat(g.velocity * dt)), maxTop)
        g.scrollY = next
        sv.contentOffset.y = next - inset.top
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 12) {
            Button {
                #if DEBUG
                // `-fakeSinging`: the mic button sings the song itself, for demo videos.
                if ProcessInfo.processInfo.arguments.contains("-fakeSinging") { toggleSimulation(); return }
                #endif
                if listener.state == .off { startListening() } else { listener.stop() }
            } label: {
                micIcon.font(.title3).frame(width: 36, height: 36)
            }
            .accessibilityLabel(listener.state == .off && simulation == nil ? "Listen" : "Stop listening")
            Group {
                if transposing {
                    keyControls.transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    StatusLine(state: listener.state, heard: heard, simulating: simulation != nil)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Opens and closes the key controls. Closed, it still shows the
            // key if the song is transposed.
            Button {
                withAnimation(.snappy(duration: 0.25)) { transposing.toggle() }
            } label: {
                HStack(spacing: 4) {
                    if transposing {
                        Image(systemName: "xmark").font(.body.weight(.semibold))
                    } else {
                        if shift != 0 { Text(shiftLabel).font(.footnote.monospacedDigit().bold()).foregroundStyle(Style.chordColor) }
                        Text("♯♭").font(.system(size: 19, weight: .semibold))
                    }
                }
                .frame(minWidth: 36, minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(transposing ? "Close key controls" : "Change key")
        }
        // Inset from the sides for the screen's rounded corners, and pulled
        // halfway down into the home indicator's space, which is otherwise
        // just empty bar.
        .padding(.horizontal, 26).padding(.top, 6)
        .padding(.bottom, -bottomInset / 2)
        .background(.bar)
        .overlay(alignment: .topTrailing) {
            if let toast {
                Text(toast)
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
                    .padding(.trailing, 16)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { toastHeight = $0 }
                    .offset(y: -toastHeight - 8)   // just above the bar
                    .transition(.opacity.combined(with: .offset(y: 6)))
                    .allowsHitTesting(false)
            }
        }
    }

    private var shiftLabel: String { shift == 0 ? "0" : shift > 0 ? "+\(shift)" : "\(shift)" }

    /// Down a semitone, the key, up a semitone; and the heart jumps to the
    /// next key that suits your favorite chords. Twelve either way is home.
    private var keyControls: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 0)
            Button { favoriteKey() } label: {
                Image(systemName: "heart")
                    .overlay { Image(systemName: "questionmark").font(.system(size: 8, weight: .heavy)).offset(y: -1) }
                    .font(.title3).frame(width: 40, height: 36)
            }
            .accessibilityLabel("Next key for your favorite chords")
            Button { shift = shift - 1 <= -12 ? 0 : shift - 1 } label: {
                Image(systemName: "minus").font(.body.weight(.semibold)).frame(width: 40, height: 36)
            }
            Text(shiftLabel)
                .font(.body.monospacedDigit().bold()).foregroundStyle(Style.chordColor)
                .frame(minWidth: 34)
                .contentTransition(.numericText(value: Double(shift)))
                .animation(.snappy, value: shift)
            Button { shift = shift + 1 >= 12 ? 0 : shift + 1 } label: {
                Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 40, height: 36)
            }
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder private var micIcon: some View {
        // A simulated singer shows as listening.
        switch simulation != nil ? .listening : listener.state {
        case .off: Image(systemName: "mic.slash").foregroundStyle(.secondary)
        case .preparing: ProgressView()
        case .listening: Image(systemName: "waveform").foregroundStyle(.green).symbolEffect(.variableColor.iterative)
        case .failed: Image(systemName: "exclamationmark.triangle").foregroundStyle(.red)
        }
    }

    private var menu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Toggle("Voice isolation", systemImage: "person.wave.2", isOn: Binding(
                    get: { listener.voiceIsolation },
                    set: { listener.voiceIsolation = $0; if listener.state != .off { startListening() } }))
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    /// Feeds the lyrics through the follower as a sloppy singer would sound,
    /// to see following and scrolling without singing.
    private func toggleSimulation() {
        log?.log("simulate", ["on": simulation == nil])
        if let s = simulation { s.cancel(); simulation = nil; return }
        listener.stop()
        let start = max(anchor, position + 1)
        let words = song.words
        simulation = Task { @MainActor in
            var pending: [String] = []
            for (k, w) in words.enumerated() where k >= start {
                try? await Task.sleep(for: .milliseconds(380))
                if Task.isCancelled { return }
                let r = Double.random(in: 0..<1)
                if r < 0.15 { } else if r < 0.3 { pending.append(String(w.lowercased().shuffled())) }
                else { pending.append(w.lowercased()) }
                receive(pending.joined(separator: " "), isFinal: false)
                if pending.count >= 6 { receive(pending.joined(separator: " "), isFinal: true); pending = [] }
            }
            simulation = nil
        }
    }
}

/// The line under the song: listener status, or what was just heard.
private struct StatusLine: View {
    let state: SpeechListener.State
    let heard: HeardText
    let simulating: Bool

    var body: some View {
        if let message {
            Text(message)
                .font(.footnote).foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            Ticker(heard: heard)
        }
    }

    /// A status message instead of the ticker, if there is one.
    private var message: String? {
        switch state {
        case .off: return simulating ? nil : "Not listening"
        case .preparing(let m): return m
        case .listening: return heard.words.isEmpty ? "Listening…" : nil
        case .failed(let m): return m
        }
    }
}

struct Ripple: Identifiable {
    let id = UUID()
    let point: CGPoint
}

/// A quick ring spreading out from a tap.
private struct RippleView: View {
    let ripple: Ripple
    @State private var spread = false

    var body: some View {
        ZStack {
            Circle().fill(Style.chordColor.opacity(spread ? 0 : 0.25))
            Circle().stroke(Style.chordColor.opacity(spread ? 0 : 0.8), lineWidth: 2)
        }
        .frame(width: 56, height: 56)
        .scaleEffect(spread ? 1 : 0.2)
        .position(ripple.point)
        .allowsHitTesting(false)
        .onAppear { withAnimation(.easeOut(duration: 0.25)) { spread = true } }
    }
}

/// What was heard, as a marquee: the whole line slides left as one piece.
/// New words are laid out past the right edge, out of sight, and the line
/// eases them in, frame by frame. Words that drop off the front were
/// already scrolled past, so their width goes into how far the line has run
/// and nothing on screen moves. Faded out at the left.
///
/// The easing is done by hand on a display-rate timeline rather than with
/// SwiftUI animation, which also animated the words inside the line.
private struct Ticker: View {
    let heard: HeardText
    /// Where the line should have scrolled to, from the first word heard.
    @State private var target: CGFloat?
    @State private var motion = Motion()

    final class Motion {
        var shown: CGFloat = 0
        var last: Date?

        func step(toward target: CGFloat, at now: Date) -> CGFloat {
            let dt = last.map { min(now.timeIntervalSince($0), 0.1) } ?? 0
            last = now
            shown += (target - shown) * (1 - exp(-dt / 0.12))
            if abs(target - shown) < 0.25 { shown = target }
            return shown
        }
    }

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation) { tl in
                let x = target.map { motion.step(toward: $0, at: tl.date) } ?? 0
                HStack(spacing: HeardText.spacing) {
                    ForEach(heard.words) { word in
                        Text(word.text)
                            .fixedSize()
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { heard.widths[word.id] = $0 }
                    }
                }
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize()
                .transaction { $0.animation = nil }
                // Keep the end of the line at the right edge. Measured with
                // the layout, so a word dropping off the front, which adds
                // to `dropped` what it takes from the width, leaves it alone.
                .onGeometryChange(for: CGFloat.self) { heard.dropped + $0.size.width } action: { end in
                    if target == nil { motion.shown = end - g.size.width }
                    target = end - g.size.width
                }
                .offset(x: heard.dropped - x)
                .frame(width: g.size.width, height: g.size.height, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 18, maxHeight: 18)
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.15)],
                             startPoint: .leading, endPoint: .trailing))
    }
}
