import Foundation

/// A stringed instrument's open strings as MIDI notes, in the order a chord
/// chart draws them: left to right, the low (thick) string first.
public enum Tuning {
    public static let guitar = [40, 45, 50, 55, 59, 64]      // E A D G B E
    public static let ukulele = [67, 60, 64, 69]             // G C E A, high G

    public static let noteNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    public static func name(_ midi: Int) -> String { noteNames[((midi % 12) + 12) % 12] }
}

/// One way to play a chord: a fret per string, low string first.
public struct Voicing: Hashable, Sendable, Codable {
    /// nil: the string isn't played. 0: open.
    public var frets: [Int?]
    /// Which finger frets each string (1 = index), 0 if none or unknown.
    public var fingers: [Int]
    /// Frets held down across several strings by one finger.
    public var barres: [Int]

    public init(frets: [Int?], fingers: [Int]? = nil, barres: [Int] = []) {
        self.frets = frets
        self.fingers = fingers ?? Array(repeating: 0, count: frets.count)
        self.barres = barres
    }

    /// The strings a barre at `fret` lies across.
    public func barreSpan(_ fret: Int) -> ClosedRange<Int>? {
        let on = frets.indices.filter { frets[$0] == fret }
        guard let lo = on.first, let hi = on.last, lo < hi else { return nil }
        return lo...hi
    }
}

/// Works out playable voicings for any chord on any tuning: every
/// combination of chord tones within a four-fret hand position, kept if it
/// has the notes the chord needs and four fingers can hold it, then ranked
/// the way chord books tend to: low on the neck, few fingers, open strings,
/// the root in the bass, no gaps.
public enum VoicingFinder {
    public static func voicings(for chord: ChordTones, tuning: [Int], limit: Int = 8, maxFret: Int = 12) -> [Voicing] {
        guard !tuning.isEmpty else { return [] }
        // Fall back to fewer notes when there are too few strings for them all.
        let attempts: [(Set<Int>) -> Set<Int>] = [
            { $0 },
            { $0.subtracting([0]) },
            { $0.filter { [3, 4, 10, 11, 9].contains($0) } },
        ]
        let required = Set(chord.tones.filter { !$0.optional }.map(\.interval))
        for relax in attempts {
            let found = search(chord, tuning: tuning, required: relax(required), maxFret: maxFret)
            if !found.isEmpty {
                return Array(found.sorted { $0.cost < $1.cost }.prefix(limit).map(\.voicing))
            }
        }
        return []
    }

    private struct Scored { var voicing: Voicing; var cost: Double }

    private static func search(_ chord: ChordTones, tuning: [Int], required: Set<Int>, maxFret: Int) -> [Scored] {
        let n = tuning.count
        let pcs = chord.pitchClasses
        let bassPC = chord.bass ?? chord.root
        // On a re-entrant instrument (a ukulele's high G) the lowest note
        // isn't really a bass line, so it matters much less which it is.
        let hasBass = zip(tuning, tuning.dropFirst()).allSatisfy { $0 < $1 }
        let minSounding = n <= 3 ? n : max(3, n - 2)
        var out: [Scored] = []

        for start in 1...max(1, maxFret - 3) {
            let window = start...(start + 3)
            let options: [[Int?]] = tuning.map { open in
                var o: [Int?] = [nil]
                if pcs.contains(open % 12) { o.append(0) }
                for f in window where pcs.contains((open + f) % 12) { o.append(f) }
                return o
            }
            var frets = [Int?](repeating: nil, count: n)
            // Cut off early once a shape has too many gaps or fingers: a
            // finger for each fret above the window's first, one for that.
            func visit(_ s: Int, muted: Int, above: Int, atStart: Bool) {
                if s == n { if let v = score(frets) { out.append(v) }; return }
                for f in options[s] {
                    let m = muted + (f == nil ? 1 : 0)
                    let a = above + ((f ?? 0) > start ? 1 : 0)
                    let st = atStart || f == start
                    guard n - m >= minSounding, a + (st ? 1 : 0) <= 4 else { continue }
                    frets[s] = f
                    visit(s + 1, muted: m, above: a, atStart: st)
                }
            }
            func score(_ frets: [Int?]) -> Scored? {
                let sounding = frets.indices.filter { frets[$0] != nil }
                guard sounding.count >= minSounding else { return nil }
                let fretted = frets.compactMap { $0 }.filter { $0 > 0 }
                // Each shape belongs to the window starting at its lowest fret.
                if let lo = fretted.min() { guard lo == start else { return nil } } else if start != 1 { return nil }
                let intervals = Set(sounding.map { (tuning[$0] + frets[$0]! - chord.root + 120) % 12 })
                guard required.isSubset(of: intervals) else { return nil }
                if chord.bass != nil, hasBass {
                    let low = sounding.min { tuning[$0] + frets[$0]! < tuning[$1] + frets[$1]! }!
                    guard (tuning[low] + frets[low]!) % 12 == bassPC else { return nil }
                }
                guard let (fingers, barre) = fingering(frets) else { return nil }

                var cost = 0.0
                // Up the neck costs more past the first few frets.
                if let lo = fretted.min(), let hi = fretted.max() {
                    cost += Double(lo - 1) * 0.3 + Double(max(0, hi - 4)) * 0.6
                    if hi - lo > 2 { cost += 2.0 }               // a stretch
                }
                cost += Double(fingers.max() ?? 0) * 0.4
                if barre != nil { cost += 0.5 }
                // Unplayed strings: fine at the bass end of a guitar, awkward
                // elsewhere, and a four-string instrument wants them all.
                let firstSounding = sounding.first!
                for s in frets.indices where frets[s] == nil {
                    cost += s < firstSounding ? (n <= 4 ? 2.5 : 1.0) : 3.0
                }
                cost -= Double(frets.filter { $0 == 0 }.count) * 0.2
                let optionalMissing = chord.tones.filter { !intervals.contains($0.interval) }.count
                cost += Double(optionalMissing) * 1.0
                let low = sounding.min { tuning[$0] + frets[$0]! < tuning[$1] + frets[$1]! }!
                if (tuning[low] + frets[low]!) % 12 != bassPC { cost += hasBass ? 3.0 : 0.3 }
                return Scored(voicing: Voicing(frets: frets, fingers: fingers, barres: barre.map { [$0] } ?? []), cost: cost)
            }
            visit(0, muted: 0, above: 0, atStart: false)
        }
        return out
    }

    /// Fingers for a shape, or nil if it takes more than four. The index
    /// finger barres the lowest fret when that fret is on several strings
    /// with nothing open or lower between them.
    static func fingering(_ frets: [Int?]) -> ([Int], Int?)? {
        var fingers = [Int](repeating: 0, count: frets.count)
        let fretted = frets.indices.filter { (frets[$0] ?? 0) > 0 }
        guard let lo = fretted.map({ frets[$0]! }).min() else { return (fingers, nil) }
        let atLo = fretted.filter { frets[$0] == lo }
        var barre: Int?
        if atLo.count >= 2, (atLo.first!...atLo.last!).allSatisfy({ (frets[$0] ?? 0) >= lo }) {
            barre = lo
            for s in atLo { fingers[s] = 1 }
        }
        var next = barre == nil ? 1 : 2
        let rest = fretted.filter { fingers[$0] == 0 }.sorted { (frets[$0]!, $0) < (frets[$1]!, $1) }
        for s in rest { fingers[s] = next; next += 1 }
        guard next <= 5 else { return nil }
        return (fingers, barre)
    }
}

/// Chord shapes from chords-db (github.com/tombatossals/chords-db, MIT; see
/// Resources/chords-db-LICENSE.txt), converted by scripts/import-chords-db.py.
public final class ChordLibrary: Sendable {
    public enum Instrument: String, Sendable { case guitar, ukulele }

    public static let shared = ChordLibrary()

    /// ChordTones.key → shapes, per instrument.
    private let shapes: [Instrument: [String: [Voicing]]]

    private init() {
        struct Position: Decodable { let f: [Int]; let g: [Int]; let b: [Int] }
        var shapes: [Instrument: [String: [Voicing]]] = [:]
        if let url = Bundle.module.url(forResource: "chords", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let db = try? JSONDecoder().decode([String: [String: [String: [Position]]]].self, from: data) {
            for instrument in [Instrument.guitar, .ukulele] {
                var byKey: [String: [Voicing]] = [:]
                for (root, suffixes) in db[instrument.rawValue] ?? [:] {
                    for (suffix, positions) in suffixes {
                        guard let chord = ChordTones.parse(Self.name(root: root, suffix: suffix)) else { continue }
                        byKey[chord.key, default: []] += positions.map {
                            Voicing(frets: $0.f.map { $0 < 0 ? nil : $0 }, fingers: $0.g, barres: $0.b)
                        }
                    }
                }
                shapes[instrument] = byKey
            }
        }
        self.shapes = shapes
    }

    /// The book shapes for a chord, best first. A slash chord the book
    /// doesn't have uses the plain chord's shapes that already have that
    /// bass note lowest.
    /// The chord name for a chords-db root and suffix: ("Fsharp", "m7") is
    /// F#m7. Its one "7sg" (C only) is the seventh over the fifth: C7/G.
    static func name(root: String, suffix: String) -> String {
        let root = root.replacingOccurrences(of: "sharp", with: "#")
        switch suffix {
        case "major": return root
        case "minor": return root + "m"
        case "7sg": return root + "7/" + Chord.transpose(root, by: 7, preferFlats: false)
        default: return root + suffix
        }
    }

    public func voicings(for chord: ChordTones, on instrument: Instrument) -> [Voicing] {
        guard let book = shapes[instrument] else { return [] }
        if let exact = book[chord.key] { return exact }
        guard let bass = chord.bass else { return [] }
        let plain = chord.withoutBass
        let tuning = instrument == .guitar ? Tuning.guitar : Tuning.ukulele
        return (book[plain.key] ?? []).filter { v in
            let sounding = v.frets.indices.filter { v.frets[$0] != nil }
            guard let low = sounding.min(by: { tuning[$0] + v.frets[$0]! < tuning[$1] + v.frets[$1]! }) else { return false }
            return (tuning[low] + v.frets[low]!) % 12 == bass
        }
    }

}
