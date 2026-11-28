import Foundation

public enum ChordPro {
    public static func parse(_ source: String, id: String) -> Song {
        var song = Song(id: id, title: id, artist: "", lines: [], words: [])
        for raw in source.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("{") && line.hasSuffix("}") {
                directive(String(line.dropFirst().dropLast()), into: &song)
            } else if line.isEmpty {
                if let last = song.lines.last, last != .blank { song.lines.append(.blank) }
            } else {
                let (text, chords) = splitInline(line)
                let units = layoutUnits(text: text, chords: chords, firstWordIndex: song.words.count)
                for u in units where u.wordIndex != nil { song.words.append(u.text) }
                song.lines.append(.lyrics(LyricLine(units: units)))
            }
        }
        while song.lines.last == .blank { song.lines.removeLast() }
        return song
    }

    private static func directive(_ body: String, into song: inout Song) {
        let pieces = body.split(separator: ":", maxSplits: 1)
        let key = pieces[0].trimmingCharacters(in: .whitespaces).lowercased()
        let value = pieces.count > 1 ? pieces[1].trimmingCharacters(in: .whitespaces) : ""
        switch key {
        case "title", "t": song.title = value
        case "artist", "a": song.artist = value
        case "capo": song.capo = Int(value)
        case "source": song.source = value
        case "comment", "c", "section":
            if let last = song.lines.last, last != .blank, !song.lines.isEmpty { song.lines.append(.blank) }
            song.lines.append(.section(value))
        default: break
        }
    }

    /// `"Un[G]til we"` → (`"Until we"`, [(2, "G")]). Offsets count Characters.
    static func splitInline(_ line: String) -> (String, [(Int, String)]) {
        var text = "", chords: [(Int, String)] = [], count = 0
        var i = line.startIndex
        while i < line.endIndex {
            if line[i] == "[", let close = line[i...].firstIndex(of: "]") {
                chords.append((count, String(line[line.index(after: i)..<close])))
                i = line.index(after: close)
            } else {
                text.append(line[i]); count += 1
                i = line.index(after: i)
            }
        }
        return (text, chords)
    }

    /// Groups text into words. Each chord stays on the lyric character its
    /// left edge was over: inside a word it splits the word into parts; over
    /// whitespace (or past the end of the line) it becomes an empty part
    /// trailing the previous word, so it renders in the gap between words.
    static func layoutUnits(text: String, chords: [(Int, String)], firstWordIndex: Int) -> [WordUnit] {
        let chars = Array(text)
        var inWord: [Int: String] = [:]
        var between: [(Int, String)] = []
        for (offset, chord) in chords {
            if offset < chars.count, !chars[offset].isWhitespace { inWord[offset] = chord }
            else { between.append((offset, chord)) }
        }
        var units: [(start: Int, end: Int, unit: WordUnit)] = []
        var wordIndex = firstWordIndex
        var i = 0
        while i < chars.count {
            if chars[i].isWhitespace { i += 1; continue }
            var j = i
            while j < chars.count, !chars[j].isWhitespace { j += 1 }
            var parts: [WordUnit.Part] = []
            var partStart = i
            for k in (i + 1)..<max(j, i + 1) where inWord[k] != nil {
                parts.append(.init(chord: inWord[partStart], text: String(chars[partStart..<k])))
                partStart = k
            }
            parts.append(.init(chord: inWord[partStart], text: String(chars[partStart..<j])))
            let sung = chars[i..<j].contains { $0.isLetter || $0.isNumber }
            units.append((i, j, WordUnit(parts: parts, wordIndex: sung ? wordIndex : nil)))
            if sung { wordIndex += 1 }
            i = j
        }
        // A chord before the first word, or on a line with no words at all,
        // gets a unit of its own so a chord-only line can still wrap.
        var leading = 0
        for (offset, chord) in between {
            let part = WordUnit.Part(chord: chord, text: "")
            if let prev = units.lastIndex(where: { $0.end <= offset && $0.end > $0.start }) {
                units[prev].unit.parts.append(part)
            } else {
                units.insert((offset, offset, WordUnit(parts: [part], wordIndex: nil)), at: leading)
                leading += 1
            }
        }
        return units.map(\.unit)
    }
}
