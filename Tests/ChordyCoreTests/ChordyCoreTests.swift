import Foundation
import Testing
@testable import ChordyCore

let songsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../Songs").standardized

/// Every song file under Songs/, in any profile's folder.
let songFiles: [URL] = {
    let all = FileManager.default.enumerator(at: songsDir, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
    return all.filter { $0.pathExtension == "cho" }
}()

func songFile(_ name: String) -> URL? { songFiles.first { $0.lastPathComponent == name + ".cho" } }

/// Songs/ isn't in git (the lyrics are copyrighted), so a fresh clone has
/// no songs and the tests that sing through one are skipped.
let haveSongs = songFile("regina-spektor--on-the-radio") != nil && songFile("radiohead--creep") != nil

func loadSong(_ name: String) throws -> Song {
    let text = try String(contentsOf: try #require(songFile(name)), encoding: .utf8)
    return ChordPro.parse(text, id: name)
}

@Suite struct ChordProTests {
    @Test func midWordChordSplitsTheWord() {
        let song = ChordPro.parse("Un[G]til we were", id: "t")
        guard case .lyrics(let line) = song.lines[0] else { Issue.record(); return }
        #expect(line.units[0].parts == [.init(chord: nil, text: "Un"), .init(chord: "G", text: "til")])
        #expect(song.words == ["Until", "we", "were"])
    }

    @Test func chordOverSpaceStaysBetweenWords() {
        let song = ChordPro.parse("radio [Eb] yes    [B7]", id: "t")
        guard case .lyrics(let line) = song.lines[0] else { Issue.record(); return }
        #expect(line.units.map(\.text) == ["radio", "yes"])
        #expect(line.units[0].parts.last == .init(chord: "Eb", text: ""))
        #expect(line.units[1].parts.last == .init(chord: "B7", text: ""))
    }

    @Test func chordOnlyLineWraps() {
        let song = ChordPro.parse("[C]  [G]  [Am]", id: "t")
        guard case .lyrics(let line) = song.lines[0] else { Issue.record(); return }
        #expect(line.units.count == 3)
        #expect(line.units.allSatisfy { $0.wordIndex == nil })
        #expect(song.words.isEmpty)
    }

    @Test(.enabled(if: haveSongs, "needs Songs/, which isn't in git"))
    func directivesAndSections() throws {
        let song = try loadSong("regina-spektor--on-the-radio")
        #expect(song.title == "On The Radio")
        #expect(song.artist == "Regina Spektor")
        #expect(song.lines.contains(.section("Hook")))
        #expect(song.words.prefix(5) == ["This", "is", "how", "it", "works"])
    }
}

@Suite struct ChordTests {
    @Test func transposes() {
        #expect(Chord.transpose("C", by: 2, preferFlats: false) == "D")
        #expect(Chord.transpose("Am7", by: 3, preferFlats: false) == "Cm7")
        #expect(Chord.transpose("Ebdim", by: 1, preferFlats: false) == "Edim")
        #expect(Chord.transpose("F", by: 5, preferFlats: true) == "Bb")
        #expect(Chord.transpose("Am/G", by: -2, preferFlats: false) == "Gm/F")
        #expect(Chord.transpose("Cmaj7", by: 1, preferFlats: true) == "Dbmaj7")
        #expect(Chord.transpose("N.C.", by: 4, preferFlats: false) == "N.C.")
        #expect(Chord.transpose("Bb", by: 0, preferFlats: false) == "Bb")
        #expect(Chord.transpose("B", by: 1, preferFlats: false) == "C")
    }

    @Test func keySpelling() {
        #expect(Chord.prefersFlats(firstChord: "C", transposedBy: 5))     // F
        #expect(!Chord.prefersFlats(firstChord: "C", transposedBy: 2))    // D
        #expect(Chord.prefersFlats(firstChord: "Am", transposedBy: 5))    // Dm
        #expect(!Chord.prefersFlats(firstChord: "Em", transposedBy: 0))
    }
}

/// A deterministic RNG so simulated mishearings are reproducible.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

@Suite(.enabled(if: haveSongs, "needs Songs/, which isn't in git"))
struct FollowerTests {
    let mishearings = ["styrofoam": "stare a foam", "catacomb": "cat a comb", "hearse": "hers",
                       "worms": "words", "decay": "the K", "november": "remember", "solo's": "so low",
                       "asleep": "a sleep", "breathe": "breed", "laughing": "loving", "knees": "needs"]
    let junk = ["yeah", "the", "uh", "and", "baby", "so", "now"]

    /// Sings `words` into the follower the way the transcriber reports:
    /// a volatile result growing word by word, finalized every few words.
    /// Returns the largest lag (in words) seen at the end of each phrase.
    /// A near miss: one letter changed, the way a recognizer mishears
    /// ("worse" → "worst"), or a known mishearing.
    func mishear(_ word: String, using rng: inout SplitMix) -> [String] {
        if let m = mishearings[word.filter { $0.isLetter || $0 == "'" }] { return m.split(separator: " ").map(String.init) }
        var c = Array(word)
        guard c.count > 2 else { return [junk.randomElement(using: &rng)!] }
        c[Int.random(in: 1..<c.count, using: &rng)] = "aeioustrnl".randomElement(using: &rng)!
        return [String(c)]
    }

    func sing(_ song: Song, follower: LyricFollower, from start: Int, seed: UInt64,
              drop: Double, garble: Double, junkRate: Double = 0, insert: Double,
              phrase: Int = 6, pace: TimeInterval = 0.38) -> (maxLag: Int, maxLead: Int, final: Int) {
        var rng = SplitMix(state: seed)
        var pending: [String] = []
        var maxLag = 0, maxLead = 0
        for (k, word) in song.words.enumerated() where k >= start {
            let time = Double(k - start) * pace
            let r = Double.random(in: 0..<1, using: &rng)
            let lower = word.lowercased()
            if r < drop {
                // missed entirely
            } else if r < drop + garble {
                pending += mishear(lower, using: &rng)
            } else if r < drop + garble + junkRate {
                pending.append(String(lower.reversed()))    // unrecognisable
            } else {
                pending.append(lower)
            }
            if Double.random(in: 0..<1, using: &rng) < insert {
                pending.append(junk.randomElement(using: &rng)!)
            }
            follower.receive(pending.joined(separator: " "), isFinal: false, at: time)
            maxLead = max(maxLead, follower.position - k)
            if (k - start + 1) % phrase == 0 {
                follower.receive(pending.joined(separator: " "), isFinal: true, at: time)
                pending = []
                maxLag = max(maxLag, k - follower.position)
            }
        }
        follower.receive(pending.joined(separator: " "), isFinal: true,
                         at: Double(song.words.count - start) * pace)
        return (maxLag, maxLead, follower.position)
    }

    @Test func followsCleanSinging() throws {
        let song = try loadSong("regina-spektor--on-the-radio")
        let f = LyricFollower(song: song)
        let r = sing(song, follower: f, from: 0, seed: 1, drop: 0, garble: 0, insert: 0)
        #expect(r.final == song.words.count - 1, "\(r)")
        #expect(r.maxLag <= 1)
    }

    @Test(arguments: Array(UInt64(1)...12))
    func catchesUpThroughNoise(seed: UInt64) throws {
        let song = try loadSong("regina-spektor--on-the-radio")
        let f = LyricFollower(song: song)
        // A fifth of words lost, a fifth misheard or garbage, plus invented words.
        let r = sing(song, follower: f, from: 0, seed: seed, drop: 0.2, garble: 0.15, junkRate: 0.05, insert: 0.1)
        #expect(r.maxLag <= 8, "fell \(r.maxLag) words behind")
        #expect(r.final >= song.words.count - 4)
    }

    @Test func neverRunsAheadOnRepeatedLines() throws {
        // "On the radio" six times at the end: singing three should land on
        // the third, not jump to the last.
        let song = try loadSong("regina-spektor--on-the-radio")
        let firstOutro = song.words.indices.first { i in
            song.words[i...].prefix(6).map { $0.lowercased() } == ["on", "the", "radio", "on", "the", "radio"]
        }!
        let f = LyricFollower(song: song)
        f.reset(to: firstOutro)
        f.receive("on the radio on the radio on the radio", isFinal: true)
        #expect(f.position == firstOutro + 8)
    }

    @Test(arguments: Array(UInt64(1)...12))
    func staysInTheChorusBeingSung(seed: UInt64) throws {
        // Creep's chorus comes three times. Singing the first one, a good
        // stretch of recognition once jumped to the last.
        let song = try loadSong("radiohead--creep")
        let chorus = song.words.indices.first { song.words[$0...].prefix(3) == ["But", "I'm", "a"] }!
        let f = LyricFollower(song: song)
        f.reset(to: chorus)
        let r = sing(song, follower: f, from: chorus, seed: seed, drop: 0.2, garble: 0.15, junkRate: 0.05, insert: 0.1)
        #expect(r.maxLead <= 6, "ran \(r.maxLead) words ahead")
    }

    @Test func followsVeryFastSinging() throws {
        let song = try loadSong("regina-spektor--on-the-radio")
        let f = LyricFollower(song: song)
        // Five words a second, all the way through.
        let r = sing(song, follower: f, from: 0, seed: 1, drop: 0, garble: 0, insert: 0, pace: 0.2)
        #expect(r.final == song.words.count - 1, "\(r)")
        #expect(r.maxLag <= 1)
    }

    @Test func quickJumpsDontAddUp() throws {
        // Three lines in one go is allowed, but that empties the reservoir:
        // a tenth of a second later it only reaches a fifth of a line on.
        let song = try loadSong("regina-spektor--on-the-radio")
        let lines = song.lines.compactMap { if case .lyrics(let l) = $0 { l.wordRange } else { nil } }
        let f = LyricFollower(song: song)
        f.receive(sung(song, lines[0].lowerBound..<lines[2].upperBound), isFinal: true, at: 0)
        #expect(f.position == lines[2].upperBound - 1)
        // "Right through that screaming crowd": 0.2 of a line is one word.
        f.receive(sung(song, lines[3]), isFinal: false, at: 0.1)
        #expect(f.position == lines[3].lowerBound)
        f.receive(sung(song, lines[3]), isFinal: false, at: 0.5)
        #expect(f.position == lines[3].upperBound - 1)
    }

    @Test func startsFromAnchor() throws {
        let song = try loadSong("regina-spektor--on-the-radio")
        let f = LyricFollower(song: song)
        // Verse 2 starts with the same line as verse 1.
        let verse2 = song.words.indices.filter { song.words[$0] == "This" }[1]
        f.reset(to: verse2)
        f.receive("this is how it works", isFinal: true)
        #expect(f.position == verse2 + 4)
        #expect(f.anchor == verse2)
    }

    /// Words `range` of the song, as the recognizer would report them.
    func sung(_ song: Song, _ range: Range<Int>) -> String {
        song.words[range].joined(separator: " ").lowercased()
    }

    @Test func waitsBeforeJumpingBack() throws {
        let song = try loadSong("regina-spektor--on-the-radio")
        let f = LyricFollower(song: song)
        for k in stride(from: 0, to: 30, by: 5) { f.receive(sung(song, k..<(k + 5)), isFinal: true, at: Double(k) * 0.4 - 12) }
        #expect(f.position == 29)
        // Singing from back in the verse: not believed at first...
        f.receive(sung(song, 9..<16), isFinal: true, at: 1)
        #expect(f.position >= 29)
        f.receive(sung(song, 16..<19), isFinal: true, at: 3.5)
        #expect(f.position >= 29)
        // ...but after five seconds of it, it is.
        f.receive(sung(song, 19..<22), isFinal: true, at: 6.2)
        #expect(f.position == 21)
    }

    @Test func forwardProgressCancelsAJumpBack() throws {
        let song = try loadSong("regina-spektor--on-the-radio")
        let f = LyricFollower(song: song)
        for k in stride(from: 0, to: 20, by: 5) { f.receive(sung(song, k..<(k + 5)), isFinal: true, at: Double(k) * 0.4 - 8) }
        f.receive(sung(song, 9..<14), isFinal: true, at: 1)
        f.receive(sung(song, 20..<25), isFinal: true, at: 3)
        #expect(f.position == 24)
        f.receive(sung(song, 25..<30), isFinal: true, at: 6.5)
        #expect(f.position == 29)
    }

    @Test func neverGetsAheadOfTheWordsHeard() throws {
        // Regression: on the phone, the first five words lit up seven, one
        // more per repeated update.
        let song = try loadSong("regina-spektor--on-the-radio")
        let f = LyricFollower(song: song)
        for k in 1...5 {
            f.receive(sung(song, 0..<k), isFinal: false)
            #expect(f.position <= k - 1, "after \(k) words")
        }
        for _ in 0..<5 { f.receive(sung(song, 0..<5), isFinal: false) }
        f.receive(sung(song, 0..<5), isFinal: true)
        #expect(f.position == 4)
    }

    @Test func ignoresChatter() throws {
        let song = try loadSong("regina-spektor--on-the-radio")
        let f = LyricFollower(song: song)
        f.receive("okay hang on let me tune this string", isFinal: true)
        #expect(f.position == -1)
    }

    @Test func skipsAheadWhenSingerSkipsALine() throws {
        let song = try loadSong("regina-spektor--on-the-radio")
        let f = LyricFollower(song: song)
        f.receive("this is how it works it feels a little worse", isFinal: true, at: 0)
        // skips "than when we drove our hearse"
        f.receive("right through that screaming crowd", isFinal: false, at: 3)
        #expect(song.words[f.position] == "crowd")
    }
}
