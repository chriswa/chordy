import Foundation

/// What a chord name means: its root, the notes in it, and a slash bass.
/// Parses the usual spellings (`Bbm7/F`, `Cmaj7`, `D7sus4`, `Em7b5`, `F#ø`,
/// `Gadd9`, `A5`, `C6/9`, `Db°7`, `E7#9`, …).
public struct ChordTones: Hashable, Sendable {
    /// Pitch classes, 0 = C.
    public var root: Int
    /// A slash bass that isn't the root.
    public var bass: Int?
    /// Root first, then upward by interval; one per pitch class.
    public var tones: [Tone]

    public struct Tone: Hashable, Sendable {
        /// Semitones above the root, 0..<12.
        public var interval: Int
        /// How it's written on a chord chart: R, 3, ♭3, 5, ♭7, 9, …
        public var label: String
        /// Whether a voicing may leave it out (the fifth, usually).
        public var optional: Bool
    }

    /// The chord without its slash bass, as `C` is to `C/Bb`.
    public var withoutBass: ChordTones {
        var c = self
        if let bass, bassOnly { c.tones.removeAll { $0.interval == (bass - root + 12) % 12 } }
        c.bass = nil
        c.bassOnly = false
        return c
    }
    /// The slash bass isn't otherwise in the chord.
    var bassOnly = false

    public var pitchClasses: Set<Int> { Set(tones.map { ($0.interval + root) % 12 }) }

    public func tone(atPitchClass pc: Int) -> Tone? {
        tones.first { ($0.interval + root) % 12 == ((pc % 12) + 12) % 12 }
    }

    /// The same chord whatever its spelling (A# vs Bb, maj7 vs Δ): pitch
    /// classes in, root, bass.
    public var key: String {
        "\(root):" + tones.map { String($0.interval) }.joined(separator: ",") + (bass.map { "/\($0)" } ?? "")
    }

    public static func parse(_ name: String) -> ChordTones? {
        var s = Substring(name.trimmingCharacters(in: .whitespaces))
        guard let (root, rest) = Chord.pitchClass(s) else { return nil }
        s = rest
        // 6/9 isn't a slash chord.
        var quality = String(s).replacingOccurrences(of: "6/9", with: "69")
        var bass: Int?
        if let slash = quality.firstIndex(of: "/") {
            guard let (b, tail) = Chord.pitchClass(Substring(quality[quality.index(after: slash)...])),
                  tail.isEmpty else { return nil }
            bass = b == root ? nil : b
            quality = String(quality[..<slash])
        }
        guard var tones = qualityTones(quality) else { return nil }
        var bassOnly = false
        if let bass, !tones.contains(where: { $0.interval == (bass - root + 12) % 12 }) {
            let i = (bass - root + 12) % 12
            tones.append(Tone(interval: i, label: defaultLabel(i), optional: false))
            tones.sort { $0.interval < $1.interval }
            bassOnly = true
        }
        return ChordTones(root: root, bass: bass, tones: tones, bassOnly: bassOnly)
    }

    // MARK: Quality

    private static func qualityTones(_ q: String) -> [Tone]? {
        var s = Substring(q.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
            .replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " ", with: ""))
        func take(_ prefixes: String...) -> Bool {
            for p in prefixes where s.hasPrefix(p) { s = s.dropFirst(p.count); return true }
            return false
        }

        // Semitones → (label, optional). Built up as the name is read.
        var third: (Int, String)? = (4, "3")
        var fifth: (Int, String, Bool)? = (7, "5", true)
        var seventh: (Int, String)?
        var extra: [Int: (String, Bool)] = [:]
        var majorSeventh = false

        if take("major", "maj", "Maj", "M", "Δ", "^") {
            majorSeventh = true
        } else if take("minor", "min", "mi", "m", "-") {
            third = (3, "♭3")
            if take("major", "maj", "Maj", "M", "Δ") { majorSeventh = true }
        } else if take("dim", "°", "o") {
            third = (3, "♭3"); fifth = (6, "♭5", false)
            if take("7") { seventh = (9, "°7") }
        } else if take("ø") {
            third = (3, "♭3"); fifth = (6, "♭5", false); seventh = (10, "♭7")
            if take("7") {}
        } else if take("aug", "+") {
            fifth = (8, "♯5", false)
        }

        // The main number: how far the chord stacks.
        func addSeventh() { seventh = seventh ?? (majorSeventh ? (11, "7") : (10, "♭7")) }
        if take("69") {
            extra[9] = ("6", false); extra[2] = ("9", false)
        } else if take("13") {
            addSeventh(); extra[2] = ("9", true); extra[9] = ("13", false)
        } else if take("11") {
            addSeventh(); extra[2] = ("9", true); extra[5] = ("11", false)
            if third?.0 == 4 { third = nil }        // a major 3rd clashes with the 11th
        } else if take("9") {
            addSeventh(); extra[2] = ("9", false)
        } else if take("7") {
            addSeventh()
        } else if take("6") {
            extra[9] = ("6", false)
        } else if take("5") {
            third = nil; fifth = (7, "5", false)
        }

        // Alterations, suspensions and additions, in any order.
        while !s.isEmpty {
            if take("sus2") { third = nil; extra[2] = ("2", false) }
            else if take("sus4", "sus") { third = nil; extra[5] = ("4", false) }
            else if take("add9", "add2", "2") { extra[2] = ("9", false) }
            else if take("add11", "add4", "4") { extra[5] = ("11", false) }
            else if take("add13", "add6") { extra[9] = ("13", false) }
            else if take("maj7", "M7", "Δ7", "Δ") { seventh = (11, "7") }
            else if take("7") { addSeventh() }
            else if take("b5", "♭5", "-5") { fifth = (6, "♭5", false) }
            else if take("#5", "♯5", "+5") { fifth = (8, "♯5", false) }
            else if take("b9", "♭9", "-9") { addSeventh(); extra[2] = nil; extra[1] = ("♭9", false) }
            else if take("#9", "♯9", "+9") { addSeventh(); extra[2] = nil; extra[3] = ("♯9", false) }
            else if take("#11", "♯11", "+11") { extra[5] = nil; extra[6] = ("♯11", false) }
            else if take("b13", "♭13", "-13") { extra[9] = nil; extra[8] = ("♭13", false) }
            else if take("no3") { third = nil }
            else if take("no5") { fifth = nil }
            else if take("alt") { addSeventh(); extra[1] = ("♭9", false); extra[3] = ("♯9", false); fifth = (6, "♭5", false) }
            else { return nil }
        }

        var byInterval: [Int: Tone] = [0: Tone(interval: 0, label: "R", optional: false)]
        func put(_ i: Int, _ label: String, _ optional: Bool) {
            if byInterval[i] == nil { byInterval[i] = Tone(interval: i, label: label, optional: optional) }
        }
        if let third { put(third.0, third.1, false) }
        if let seventh { put(seventh.0, seventh.1, false) }
        for (i, e) in extra { put(i, e.0, e.1) }
        if let fifth { put(fifth.0, fifth.1, fifth.2) }
        return byInterval.values.sorted { $0.interval < $1.interval }
    }

    static func defaultLabel(_ interval: Int) -> String {
        ["R", "♭9", "9", "♭3", "3", "4", "♭5", "5", "♯5", "6", "♭7", "7"][interval]
    }
}

extension ChordTones {
    /// The same chord moved up `semitones`.
    public func transposed(by semitones: Int) -> ChordTones {
        var c = self
        c.root = ((root + semitones) % 12 + 12) % 12
        c.bass = bass.map { (($0 + semitones) % 12 + 12) % 12 }
        return c
    }

    /// The keys, as steps around the circle of fifths, where the fewest of
    /// a song's chords are ones you don't count as favorites. In order from
    /// the original key clockwise: 0, +1 … +6, then −5 … −1. Every key ties
    /// when there are no favorites among any of them.
    public static func favoriteKeys(_ chords: [ChordTones], isFavorite: (ChordTones) -> Bool) -> [Int] {
        let steps = Array(0...6) + Array(-5...(-1))
        let distinct = Array(Set(chords))
        let costs = steps.map { k in
            let semitones = ((7 * k) % 12 + 12) % 12
            return distinct.filter { !isFavorite($0.transposed(by: semitones)) }.count
        }
        let best = costs.min() ?? 0
        return zip(steps, costs).filter { $0.1 == best }.map(\.0)
    }
}
