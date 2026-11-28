import SwiftUI
import ChordyCore

enum Style {
    static let lyric = Font.system(size: 21)
    static let chord = Font.system(size: 15, weight: .bold)
    static let chordColor = Color.orange
    static let sung = Color.yellow.opacity(0.35)
    static let current = Color.yellow.opacity(0.75)
}

/// Where each word sits, in the song's content coordinates. A plain reference
/// so that measuring words and scrolling don't re-render the song.
final class SongGeometry {
    var words: [Int: CGRect] = [:]
    /// Visible region in content coordinates.
    var visibleTop: CGFloat = 0
    var visibleHeight: CGFloat = 0
    var contentHeight: CGFloat = 0
    /// The scroll view's top inset (under the nav bar). ScrollPosition's y is
    /// a raw content offset, so it's visibleTop minus this.
    var insetTop: CGFloat = 0
}

struct LyricLineView: View, Equatable {
    let index: Int
    let line: LyricLine
    let transpose: Int
    let flats: Bool
    /// Sung words on this line (clipped to it), and the word being sung.
    let sung: ClosedRange<Int>?
    let current: Int?
    let geometry: SongGeometry
    let onTapWord: (Int) -> Void

    static func == (a: Self, b: Self) -> Bool {
        a.index == b.index && a.transpose == b.transpose && a.flats == b.flats
            && a.sung == b.sung && a.current == b.current
    }

    var body: some View {
        let chords = line.hasChords
        FlowLayout(wordSpacing: 7, rowSpacing: 4, continuationIndent: 18) {
            ForEach(Array(line.units.enumerated()), id: \.offset) { _, unit in
                WordView(unit: unit, showChords: chords, transpose: transpose, flats: flats,
                         highlight: highlight(unit.wordIndex), geometry: geometry)
                    .contentShape(Rectangle())
                    .onTapGesture { if let w = unit.wordIndex { onTapWord(w) } }
            }
        }
        .padding(.vertical, 3)
    }

    private func highlight(_ word: Int?) -> Color? {
        guard let word else { return nil }
        if word == current { return Style.current }
        if let sung, sung.contains(word) { return Style.sung }
        return nil
    }
}

private struct WordView: View {
    let unit: WordUnit
    let showChords: Bool
    let transpose: Int
    let flats: Bool
    let highlight: Color?
    let geometry: SongGeometry

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(unit.parts.enumerated()), id: \.offset) { _, part in
                VStack(alignment: .leading, spacing: 0) {
                    if showChords {
                        Text(part.chord.map { Chord.transpose($0, by: transpose, preferFlats: flats) } ?? " ")
                            .font(Style.chord)
                            .foregroundStyle(Style.chordColor)
                            .padding(.trailing, part.chord == nil ? 0 : 6)
                            .fixedSize()
                    }
                    Text(part.text.isEmpty ? " " : part.text)
                        .font(Style.lyric)
                        .fixedSize()
                        .background(part.text.isEmpty ? nil : highlight)
                }
            }
        }
        .animation(.easeOut(duration: 0.25), value: highlight)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("song")) } action: { frame in
            if let w = unit.wordIndex { geometry.words[w] = frame }
        }
    }
}

/// Lays words out left to right, wrapping to new rows; wrapped rows are
/// indented so a continuation reads as one lyric line.
struct FlowLayout: Layout {
    var wordSpacing: CGFloat
    var rowSpacing: CGFloat
    var continuationIndent: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placed = arrange(width: bounds.width, subviews: subviews)
        for (sub, point) in zip(subviews, placed.points) {
            sub.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = continuationIndent
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width
            maxX = max(maxX, x)
            x += wordSpacing
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: min(maxX, width), height: y + rowHeight), points)
    }
}
