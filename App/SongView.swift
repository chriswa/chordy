import SwiftUI
import ChordyCore

struct SongView: View {
    let song: Song

    @State private var follower: LyricFollower
    @State private var position = -1
    @State private var anchor = 0
    @State private var heard = ""
    @State private var transpose: Int
    @State private var listener = SpeechListener()
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var geometry = SongGeometry()
    @State private var userScrolling = false
    @State private var simulation: Task<Void, Never>?
    @State private var log: SessionLog?
    @Environment(\.scenePhase) private var scenePhase

    init(song: Song) {
        self.song = song
        _follower = State(initialValue: LyricFollower(words: song.words))
        _transpose = State(initialValue: SongPrefs.transpose(song.id))
    }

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
        }
        .scrollPosition($scroll)
        .onScrollGeometryChange(for: [CGFloat].self) { g in
            [g.contentOffset.y + g.contentInsets.top,
             g.containerSize.height - g.contentInsets.top - g.contentInsets.bottom,
             g.contentSize.height, g.contentInsets.top]
        } action: { _, v in
            geometry.visibleTop = v[0]; geometry.visibleHeight = v[1]; geometry.contentHeight = v[2]; geometry.insetTop = v[3]
        }
        .onScrollPhaseChange { _, phase in
            switch phase {
            case .tracking, .interacting, .decelerating:
                userScrolling = true
            case .idle:
                if userScrolling { userScrolling = false; followFromVisibleTop() }
            default: break
            }
        }
        .safeAreaInset(edge: .bottom) { controls }
        .navigationTitle(song.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { menu }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            log = SessionLog(songID: song.id)
            log?.log("open", ["song": song.id, "words": song.words.count, "transpose": transpose,
                              "voiceIsolation": listener.voiceIsolation,
                              "build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String])
            listener.onResult = { text, isFinal in receive(text, isFinal: isFinal) }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-simulate") { toggleSimulation(); return }
            #endif
            startListening()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            log?.log("close", ["position": position])
            simulation?.cancel()
            listener.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { if listener.state == .off { startListening() } }
            else if phase == .background { listener.stop() }
        }
        .onChange(of: transpose) { _, t in
            SongPrefs.setTranspose(t, song.id)
            log?.log("transpose", ["value": t])
        }
        .onChange(of: listener.state) { _, state in log?.log("listener", ["state": "\(state)"]) }
        .onChange(of: scenePhase) { _, phase in log?.log("scene", ["phase": "\(phase)"]) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
            if let capo = song.capo { Text("Capo \(capo)").font(.subheadline.bold()).foregroundStyle(Style.chordColor) }
        }
        .padding(.bottom, 8)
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
                          current: range.flatMap { $0.contains(position) ? position : nil },
                          geometry: geometry, onTapWord: { followFrom($0) })
                .equatable()
        }
    }

    /// The part of anchor...position on a line, so a line only re-renders
    /// when its own highlighting changes.
    private func sungRange(in r: Range<Int>) -> ClosedRange<Int>? {
        let lo = max(anchor, r.lowerBound), hi = min(position, r.upperBound - 1)
        return lo <= hi ? lo...hi : nil
    }

    // MARK: Following

    private func startListening() {
        let distinctive = Set(song.words.map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { $0.count >= 4 })
        listener.start(contextualStrings: Array(distinctive.prefix(100)))
    }

    private func receive(_ text: String, isFinal: Bool) {
        let from = follower.position
        let moved = follower.receive(text, isFinal: isFinal)
        let d = follower.decision
        log?.log(isFinal ? "final" : "volatile", [
            "text": text, "from": from, "to": follower.position, "anchor": follower.anchor,
            "outcome": d.outcome, "best": d.best, "score": d.score.map { ($0 * 100).rounded() / 100 },
            "stay": d.stay.map { ($0 * 100).rounded() / 100 },
            "heldFor": d.heldSince.map { ((ProcessInfo.processInfo.systemUptime - $0) * 10).rounded() / 10 },
        ])
        if moved {
            position = follower.position
            anchor = follower.anchor
            autoScroll()
        }
        heard = follower.heard
    }

    private func followFrom(_ word: Int, reason: String = "tap") {
        log?.log("anchor", ["reason": reason, "word": word, "visibleTop": Double(geometry.visibleTop)])
        follower.reset(to: word)
        position = follower.position
        anchor = follower.anchor
        heard = ""
    }

    /// After a swipe, listen for the first line on screen.
    private func followFromVisibleTop() {
        let top = geometry.visibleTop
        let first = geometry.words.filter { $0.value.minY >= top - 1 }.map(\.key).min()
        followFrom(first ?? song.words.count, reason: "swipe")
    }

    /// Once the current word passes the middle of the screen, ease it back
    /// up to the middle.
    private func autoScroll() {
        guard !userScrolling, position >= 0, let frame = geometry.words[position] else { return }
        let g = geometry
        let middle = g.visibleTop + g.visibleHeight * 0.5
        guard frame.midY > middle || frame.minY < g.visibleTop else { return }
        let top = min(max(0, frame.midY - g.visibleHeight * 0.5), max(0, g.contentHeight - g.visibleHeight))
        log?.log("autoscroll", ["word": position, "from": Double(g.visibleTop), "to": Double(top)])
        withAnimation(.easeInOut(duration: 0.9)) { scroll.scrollTo(y: top - g.insetTop) }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 12) {
            Button {
                if listener.state == .off { startListening() } else { listener.stop() }
            } label: {
                micIcon.font(.title3).frame(width: 36, height: 36)
            }
            Text(statusText)
                .font(.footnote).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                Button { transpose -= 1 } label: { Image(systemName: "minus").frame(width: 36, height: 36) }
                Text(transpose == 0 ? "0" : transpose > 0 ? "+\(transpose)" : "\(transpose)")
                    .font(.body.monospacedDigit().bold()).foregroundStyle(Style.chordColor)
                    .frame(minWidth: 30)
                    .onTapGesture(count: 2) { transpose = 0 }
                Button { transpose += 1 } label: { Image(systemName: "plus").frame(width: 36, height: 36) }
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(.bar)
    }

    @ViewBuilder private var micIcon: some View {
        switch listener.state {
        case .off: Image(systemName: "mic.slash").foregroundStyle(.secondary)
        case .preparing: ProgressView()
        case .listening: Image(systemName: "waveform").foregroundStyle(.green).symbolEffect(.variableColor.iterative)
        case .failed: Image(systemName: "exclamationmark.triangle").foregroundStyle(.red)
        }
    }

    private var statusText: String {
        switch listener.state {
        case .off: return simulation == nil ? "Not listening" : heard
        case .preparing(let m): return m
        case .listening: return heard.isEmpty ? "Listening…" : heard
        case .failed(let m): return m
        }
    }

    private var menu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Start from the top", systemImage: "arrow.up.to.line") {
                    withAnimation { scroll.scrollTo(edge: .top) }
                    followFrom(0, reason: "top")
                }
                Toggle("Voice isolation", systemImage: "person.wave.2", isOn: Binding(
                    get: { listener.voiceIsolation },
                    set: { listener.voiceIsolation = $0; if listener.state != .off { startListening() } }))
                Button("Transpose to original key", systemImage: "arrow.uturn.backward") { transpose = 0 }
                    .disabled(transpose == 0)
                #if DEBUG
                Button(simulation == nil ? "Simulate singing" : "Stop simulation", systemImage: "play.circle") {
                    toggleSimulation()
                }
                #endif
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    #if DEBUG
    /// Feeds the lyrics through the follower as a sloppy singer would sound,
    /// to see following and scrolling without singing.
    private func toggleSimulation() {
        log?.log("simulate", ["on": simulation == nil])
        if let s = simulation { s.cancel(); simulation = nil; return }
        listener.stop()
        let start = max(follower.anchor, follower.position + 1)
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
    #endif
}
