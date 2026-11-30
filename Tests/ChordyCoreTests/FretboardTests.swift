import Foundation
import Testing
@testable import ChordyCore

private func shape(_ v: Voicing?) -> String {
    guard let v else { return "none" }
    return v.frets.map { $0.map { $0 > 9 ? "(\($0))" : String($0) } ?? "x" }.joined()
}

@Suite struct ChordTonesTests {
    @Test(arguments: [
        ("C", ["R", "3", "5"]), ("Am", ["R", "♭3", "5"]), ("G7", ["R", "3", "5", "♭7"]),
        ("Cmaj7", ["R", "3", "5", "7"]), ("Bbm7/F", ["R", "♭3", "5", "♭7"]),
        ("Dsus4", ["R", "4", "5"]), ("Asus2", ["R", "2", "5"]), ("E7sus4", ["R", "4", "5", "♭7"]),
        ("Em7b5", ["R", "♭3", "♭5", "♭7"]), ("F#ø", ["R", "♭3", "♭5", "♭7"]), ("Bdim7", ["R", "♭3", "♭5", "°7"]),
        ("Gadd9", ["R", "9", "3", "5"]), ("A5", ["R", "5"]), ("C6/9", ["R", "9", "3", "5", "6"]),
        ("E7#9", ["R", "♯9", "3", "5", "♭7"]), ("Caug", ["R", "3", "♯5"]), ("CmMaj7", ["R", "♭3", "5", "7"]),
        ("C9", ["R", "9", "3", "5", "♭7"]), ("Cm6", ["R", "♭3", "5", "6"]), ("D/F#", ["R", "3", "5"]),
        ("C/Bb", ["R", "3", "5", "♭7"]),
    ])
    func parses(_ name: String, _ labels: [String]) throws {
        let c = try #require(ChordTones.parse(name))
        #expect(c.tones.map(\.label) == labels)
    }

    @Test func notChords() {
        for s in ["N.C.", "x2", "", "Hello"] { #expect(ChordTones.parse(s) == nil) }
    }

    @Test func favoriteKeysFindTheLeastUnfavoredKeys() {
        let song = ["G", "C", "D", "Em"].map { ChordTones.parse($0)! }
        let fav = Set(["Am", "D", "E", "F#m"].map { ChordTones.parse($0)!.key })
        // Up a fifth: D G A Bm (D only). Up two: A D E F#m (three favorites, one miss).
        let keys = ChordTones.favoriteKeys(song) { fav.contains($0.key) }
        #expect(keys == [2])
        #expect(ChordTones.favoriteKeys(song) { _ in false }.count == 12)
    }

    @Test func spellingsShareAKey() {
        #expect(ChordTones.parse("A#m7")?.key == ChordTones.parse("Bbmin7")?.key)
        #expect(ChordTones.parse("CΔ7")?.key == ChordTones.parse("Cmaj7")?.key)
        #expect(ChordTones.parse("D/F#")?.key != ChordTones.parse("D")?.key)
    }
}

@Suite struct ChordLibraryTests {
    @Test func bookShapes() {
        let lib = ChordLibrary.shared
        func first(_ name: String, _ i: ChordLibrary.Instrument) -> String {
            shape(lib.voicings(for: ChordTones.parse(name)!, on: i).first)
        }
        #expect(first("C", .guitar) == "x32010")
        #expect(first("F", .guitar) == "133211")
        #expect(first("Bbm", .guitar) == first("A#m", .guitar))
        #expect(first("C", .ukulele) == "0003")
        #expect(first("D/F#", .guitar).hasPrefix("2"))
    }

    /// Every chord chords-db has is one the app can read, so none of its
    /// shapes are dropped (guitar roots are spelled "Csharp", "Fsharp").
    @Test func everyBookChordParses() throws {
        let url = try #require(Bundle.module.url(forResource: "chords", withExtension: "json"))
        let db = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: [String: [String: Any]]]
        var unread: [String] = []
        for (instrument, roots) in db { for (root, suffixes) in roots { for suffix in suffixes.keys {
            let name = ChordLibrary.name(root: root, suffix: suffix)
            if ChordTones.parse(name) == nil { unread.append("\(instrument) \(name)") }
        } } }
        #expect(unread.sorted() == [])
        #expect(shape(ChordLibrary.shared.voicings(for: ChordTones.parse("F#m")!, on: .guitar).first) == "244222")
        #expect(shape(ChordLibrary.shared.voicings(for: ChordTones.parse("Gbaug")!, on: .guitar).first) != "none")
        #expect(shape(ChordLibrary.shared.voicings(for: ChordTones.parse("C7/G")!, on: .guitar).first) == "3323xx")
    }

    /// Every chord in the library has a shape on both instruments: from the
    /// book, or else worked out, as the app does. Rare chords the book lacks
    /// (Ebmmaj13; Em/B on ukulele, whose Em shapes never have B lowest) are
    /// worked out, so this only fails for a chord the app can't show at all.
    @Test func everySongChordIsCovered() throws {
        let files = songFiles
        var missing: [String] = []
        for file in files {
            let song = ChordPro.parse(try String(contentsOf: file, encoding: .utf8), id: file.lastPathComponent)
            for line in song.lines {
                guard case .lyrics(let l) = line else { continue }
                for unit in l.units { for part in unit.parts {
                    guard let name = part.chord else { continue }
                    guard let c = ChordTones.parse(name) else { missing.append(name); continue }
                    for i in [ChordLibrary.Instrument.guitar, .ukulele]
                    where ChordLibrary.shared.voicings(for: c, on: i).isEmpty
                        && VoicingFinder.voicings(for: c, tuning: i == .guitar ? Tuning.guitar : Tuning.ukulele).isEmpty {
                        missing.append("\(name) \(i)")
                    }
                } }
            }
        }
        #expect(Set(missing).sorted() == [])
    }
}

@Suite struct VoicingFinderTests {
    private func best(_ name: String, _ tuning: [Int]) -> String {
        shape(VoicingFinder.voicings(for: ChordTones.parse(name)!, tuning: tuning).first)
    }

    /// The finder should find the open chords anyone would play.
    @Test(arguments: [
        ("C", "x32010"), ("G", "320003"), ("D", "xx0232"), ("A", "x02220"), ("E", "022100"),
        ("Am", "x02210"), ("Em", "022000"), ("Dm", "xx0231"), ("F", "133211"), ("D7", "xx0212"),
        ("E7", "020100"), ("B", "x24442"),
    ])
    func guitar(_ name: String, _ expected: String) {
        #expect(best(name, Tuning.guitar) == expected, "\(best(name, Tuning.guitar))")
    }

    @Test(arguments: [
        ("C", "0003"), ("G", "0232"), ("F", "2010"), ("Am", "2000"), ("A", "2100"), ("C7", "0001"),
        ("Em", "0402"), ("Dm", "2210"),
    ])
    func ukulele(_ name: String, _ expected: String) {
        #expect(best(name, Tuning.ukulele) == expected, "\(best(name, Tuning.ukulele))")
    }

    @Test func slashBassIsLowest() {
        #expect(best("D/F#", Tuning.guitar).hasPrefix("2"))
    }

    @Test func oddTuningsStillGetSomething() {
        let dadgad = [38, 45, 50, 55, 57, 62]
        #expect(best("D", dadgad) == "000000" || best("D", dadgad).hasPrefix("0"))
        let threeString = [50, 57, 62]                 // D A D
        #expect(best("Gmaj7", threeString) != "none")
    }

    @Test func eightStringsIsQuick() {
        let start = Date()
        let eight = [35, 40, 45, 50, 55, 59, 64, 69]
        for name in ["C", "F#m7", "Bb9", "Ebmaj7"] {
            #expect(!VoicingFinder.voicings(for: ChordTones.parse(name)!, tuning: eight).isEmpty)
        }
        #expect(Date().timeIntervalSince(start) < 2)
    }

    @Test func fingeringCountsBarres() throws {
        let (fingers, barre) = try #require(VoicingFinder.fingering([1, 3, 3, 2, 1, 1]))
        #expect(barre == 1)
        #expect(fingers == [1, 3, 4, 2, 1, 1])
        #expect(VoicingFinder.fingering([1, 2, 3, 4, 5, nil]) == nil)
    }
}
