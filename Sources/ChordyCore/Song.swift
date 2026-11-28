import Foundation

/// A song parsed from ChordPro. Chords are anchored to character offsets in
/// the lyric text, so they stay over their syllable however the line wraps.
public struct Song: Identifiable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var artist: String
    public var capo: Int?
    public var source: String?
    public var lines: [SongLine]
    /// Every sung word in reading order. `WordUnit.wordIndex` indexes this.
    public var words: [String]

    /// The first chord in the song, used to guess the key's spelling.
    public var firstChord: String? {
        for line in lines {
            if case .lyrics(let l) = line {
                for unit in l.units { for part in unit.parts { if let c = part.chord { return c } } }
            }
        }
        return nil
    }
}

public enum SongLine: Sendable, Hashable {
    case section(String)
    case blank
    case lyrics(LyricLine)
}

public struct LyricLine: Sendable, Hashable {
    public var units: [WordUnit]
    public var hasChords: Bool { units.contains { $0.parts.contains { $0.chord != nil } } }
    public var hasText: Bool { units.contains { $0.wordIndex != nil } }
    /// The sung words on this line, as a range into `Song.words`.
    public var wordRange: Range<Int>? {
        let idx = units.compactMap(\.wordIndex)
        guard let lo = idx.first, let hi = idx.last else { return nil }
        return lo..<(hi + 1)
    }
}

/// One word as laid out: it wraps as a whole. A chord landing mid-word splits
/// it into parts, each with its chord above. A chord with no word under it is
/// a unit with empty text and no `wordIndex`.
public struct WordUnit: Sendable, Hashable {
    public var parts: [Part]
    public var wordIndex: Int?
    public var text: String { parts.map(\.text).joined() }

    public struct Part: Sendable, Hashable {
        public var chord: String?
        public var text: String
    }
}
