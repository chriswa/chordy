import SwiftUI
import ChordyCore

enum Style {
    /// Bigger on an iPad, which tends to sit further away on a stand.
    static let scale: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 1.35 : 1
    static let lyric = Font.system(size: 21 * scale)
    static let chord = Font.system(size: 15 * scale, weight: .bold)
    /// Mint; also the app-wide accent (Assets: AccentColor), so buttons match.
    static let chordColor = Color("AccentColor")
    /// Beyond the follower's reach. The same as `reachable` for now; make
    /// it gray (say `.primary.opacity(0.6)`) to see the reach.
    static let unsung = Color.primary
    /// Lavender (Assets: Sung).
    static let sung = Color("Sung")
    /// Not sung yet, but within the follower's reach.
    static let reachable = Color.primary
}

/// Where each word sits, in the song's content coordinates. A plain reference
/// so that measuring words and scrolling don't re-render the song.
final class SongGeometry {
    var words: [Int: CGRect] = [:]
    /// Every chord on the page as shown (transposed), by line and piece.
    var chords: [String: (frame: CGRect, name: String)] = [:]
    /// Visible region in content coordinates.
    var visibleTop: CGFloat = 0
    var visibleHeight: CGFloat = 0
    var contentHeight: CGFloat = 0
    /// The scroll view's top inset (under the nav bar). ScrollPosition's y is
    /// a raw content offset, so it's visibleTop minus this.
    var insetTop: CGFloat = 0
    var contentWidth: CGFloat = 0
    /// Auto-scroll speed in points per second, smoothed between frames.
    var velocity: Double = 0
    /// Seconds of auto-scroll ticks, and the sung word's height sampled
    /// over the last few, for the singing pace.
    var clock: Double = 0
    var trail: [(t: Double, y: Double)] = []
    /// Auto-scroll's own visible top while it's moving.
    var scrollY: CGFloat?
    /// The UIScrollView under the SwiftUI ScrollView. Auto-scroll sets its
    /// offset directly: ScrollPosition doesn't hold up to per-frame updates.
    weak var scrollView: UIScrollView?
}

struct LyricLineView: View, Equatable {
    let index: Int
    let line: LyricLine
    let transpose: Int
    let flats: Bool
    /// Sung words on this line (clipped to it), and the word being sung.
    let sung: ClosedRange<Int>?
    let current: Int?
    /// Words on this line the follower can reach right now.
    let reachable: ClosedRange<Int>?
    let geometry: SongGeometry

    static func == (a: Self, b: Self) -> Bool {
        a.index == b.index && a.transpose == b.transpose && a.flats == b.flats
            && a.sung == b.sung && a.current == b.current && a.reachable == b.reachable
    }

    /// One laid-out piece: a word part's text, or the chord above it.
    private struct Piece: Identifiable {
        let id: Int
        let unit: Int
        let isChord: Bool
        let text: String
        let wordIndex: Int?
        let startsWord: Bool
    }

    private var pieces: [Piece] {
        var out: [Piece] = []
        for (u, unit) in line.units.enumerated() {
            for (p, part) in unit.parts.enumerated() {
                if let chord = part.chord {
                    out.append(Piece(id: out.count, unit: u, isChord: true,
                                     text: Chord.transpose(chord, by: transpose, preferFlats: flats),
                                     wordIndex: nil, startsWord: false))
                }
                out.append(Piece(id: out.count, unit: u, isChord: false,
                                 text: part.text.isEmpty ? " " : part.text,
                                 wordIndex: unit.wordIndex, startsWord: p == 0))
            }
        }
        return out
    }

    var body: some View {
        ChordLineLayout(wordSpacing: 7 * Style.scale, chordGap: 8 * Style.scale, rowSpacing: 4 * Style.scale,
                        continuationIndent: 18 * Style.scale) {
            ForEach(pieces) { piece in
                if piece.isChord {
                    Text(piece.text)
                        .font(Style.chord)
                        .foregroundStyle(Style.chordColor)
                        .fixedSize()
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("song")) } action: { frame in
                            geometry.chords["\(index):\(piece.id)"] = (frame, piece.text)
                        }
                        .layoutValue(key: PieceInfo.self, value: .init(unit: piece.unit, isChord: true))
                } else {
                    let color = highlight(piece.wordIndex)
                    Text(piece.text)
                        .font(Style.lyric)
                        .foregroundStyle(color)
                        .animation(.easeOut(duration: 0.25), value: color)
                        .fixedSize()
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("song")) } action: { frame in
                            if piece.startsWord, let w = piece.wordIndex { geometry.words[w] = frame }
                        }
                        .layoutValue(key: PieceInfo.self, value: .init(unit: piece.unit, isChord: false))
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func highlight(_ word: Int?) -> Color {
        guard let word else { return Style.unsung }
        if word == current { return Style.sung }
        if let sung, sung.contains(word) { return Style.sung }
        if let reachable, reachable.contains(word) { return Style.reachable }
        return Style.unsung
    }
}

private struct PieceInfo: LayoutValueKey {
    static let defaultValue = Value(unit: 0, isChord: false)
    struct Value { var unit: Int; var isChord: Bool }
}

/// Lays out a lyric line: text runs on as plain text, and each chord sits
/// over the start of its text, hanging over whatever follows. Text is only
/// pushed right when a chord would otherwise run into the previous chord.
/// Words wrap as a whole; wrapped rows are indented.
private struct ChordLineLayout: Layout {
    var wordSpacing: CGFloat
    var chordGap: CGFloat
    var rowSpacing: CGFloat
    var continuationIndent: CGFloat

    private struct Placed {
        var points: [CGPoint]
        var size: CGSize
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placed = arrange(width: bounds.width, subviews: subviews)
        for (sub, p) in zip(subviews, placed.points) {
            sub.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> Placed {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let info = subviews.map { $0[PieceInfo.self] }
        let chordHeight = zip(sizes, info).filter { $0.1.isChord }.map(\.0.height).max() ?? 0
        let textHeight = zip(sizes, info).filter { !$0.1.isChord }.map(\.0.height).max() ?? 0
        let rowHeight = chordHeight + textHeight

        // Group subview indices by word unit.
        var units: [[Int]] = []
        for i in subviews.indices {
            if i == 0 || info[i].unit != info[i - 1].unit { units.append([]) }
            units[units.count - 1].append(i)
        }

        var points = Array(repeating: CGPoint.zero, count: subviews.count)
        var row = 0
        var x: CGFloat = 0
        var chordEnd = -CGFloat.infinity
        var widest: CGFloat = 0
        var rowEmpty = true

        // Places one word starting at `start`; returns positions and extents.
        func fit(_ unit: [Int], start: CGFloat, after prevChordEnd: CGFloat)
            -> (xs: [Int: CGFloat], end: CGFloat, chordEnd: CGFloat) {
            var xs: [Int: CGFloat] = [:]
            var cursor = start, lastChordEnd = prevChordEnd, pendingChord: Int?
            for i in unit {
                if info[i].isChord { pendingChord = i; continue }
                if let c = pendingChord {
                    cursor = max(cursor, lastChordEnd + chordGap)
                    xs[c] = cursor
                    lastChordEnd = cursor + sizes[c].width
                    pendingChord = nil
                }
                xs[i] = cursor
                cursor += sizes[i].width
            }
            return (xs, max(cursor, lastChordEnd), lastChordEnd)
        }

        for unit in units {
            var placed = fit(unit, start: x, after: chordEnd)
            if !rowEmpty, placed.end > width {
                row += 1
                x = continuationIndent
                chordEnd = -.infinity
                placed = fit(unit, start: x, after: chordEnd)
            }
            let y = CGFloat(row) * (rowHeight + rowSpacing)
            for (i, px) in placed.xs {
                points[i] = CGPoint(x: px, y: info[i].isChord ? y : y + chordHeight)
            }
            let textEnd = unit.filter { !info[$0].isChord }.map { placed.xs[$0]! + sizes[$0].width }.max() ?? x
            widest = max(widest, placed.end)
            chordEnd = placed.chordEnd
            x = textEnd + wordSpacing
            rowEmpty = false
        }
        let height = units.isEmpty ? 0 : CGFloat(row + 1) * rowHeight + CGFloat(row) * rowSpacing
        return Placed(points: points, size: CGSize(width: min(widest, width), height: height))
    }
}

/// Calls `onFrame` with the frame duration on every display refresh.
final class FrameTicker: NSObject {
    var onFrame: ((Double) -> Void)?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0

    func start() {
        stop()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        // ProMotion: ask for the full 120Hz (needs CADisableMinimumFrameDurationOnPhone).
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        last = 0
    }

    @objc private func tick(_ link: CADisplayLink) {
        // Step to when this frame will be shown, not when the callback ran,
        // so motion stays even when callbacks jitter.
        let dt = last == 0 ? link.targetTimestamp - link.timestamp : link.targetTimestamp - last
        last = link.targetTimestamp
        onFrame?(min(dt, 0.1))
    }
}

/// Finds the UIScrollView that hosts this view.
struct ScrollViewFinder: UIViewRepresentable {
    let found: (UIScrollView) -> Void

    func makeUIView(context: Context) -> FinderView { FinderView(found: found) }
    func updateUIView(_ view: FinderView, context: Context) {}

    final class FinderView: UIView {
        let found: (UIScrollView) -> Void
        init(found: @escaping (UIScrollView) -> Void) {
            self.found = found
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var v = superview
            while let view = v, !(view is UIScrollView) { v = view.superview }
            if let sv = v as? UIScrollView { found(sv) }
        }
    }
}
