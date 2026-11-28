import Foundation

public enum Chord {
    static let sharps = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let flats = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

    /// Transposes a chord name like `Bbm7/F`. Anything that doesn't start with
    /// a note name (N.C., x2, …) comes back unchanged, as does every chord when
    /// `semitones` is 0, so the sheet keeps its original spelling.
    public static func transpose(_ chord: String, by semitones: Int, preferFlats: Bool) -> String {
        guard semitones % 12 != 0 else { return chord }
        let names = preferFlats ? flats : sharps
        func shift(_ s: Substring) -> (String, Substring)? {
            guard let (pc, rest) = pitchClass(s) else { return nil }
            return (names[((pc + semitones) % 12 + 12) % 12], rest)
        }
        let halves = chord.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard let (root, quality) = shift(halves[0]) else { return chord }
        var out = root + quality
        if halves.count == 2 {
            if let (bass, rest) = shift(halves[1]) { out += "/" + bass + rest } else { out += "/" + halves[1] }
        }
        return out
    }

    static func pitchClass(_ s: Substring) -> (Int, Substring)? {
        guard let first = s.first, let base = "C D EF G A B".firstIndex(of: first).map({
            "C D EF G A B".distance(from: "C D EF G A B".startIndex, to: $0)
        }) else { return nil }
        var rest = s.dropFirst()
        var pc = base
        if rest.first == "#" || rest.first == "♯" { pc += 1; rest = rest.dropFirst() }
        else if rest.first == "b" || rest.first == "♭" { pc -= 1; rest = rest.dropFirst() }
        return ((pc + 12) % 12, rest)
    }

    /// Whether the transposed key reads better in flats, judged from the
    /// song's first chord (usually the tonic).
    public static func prefersFlats(firstChord: String?, transposedBy semitones: Int) -> Bool {
        guard let c = firstChord, let (pc, rest) = pitchClass(Substring(c)) else { return false }
        let key = ((pc + semitones) % 12 + 12) % 12
        let minor = rest.hasPrefix("m") && !rest.hasPrefix("maj")
        // F Bb Eb Ab Db Gb majors; D G C F Bb Eb minors.
        return minor ? [2, 7, 0, 5, 10, 3].contains(key) : [5, 10, 3, 8, 1, 6].contains(key)
    }
}
