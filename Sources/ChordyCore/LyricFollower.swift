import Foundation

/// Tracks where the singer is in the lyrics from a stream of noisy
/// speech-to-text.
///
/// Recognition while singing over a guitar is bad: words get dropped, split,
/// merged, misheard and invented. So rather than matching word by word, every
/// update re-aligns the last few heard words against the lyrics near the
/// current position (a local alignment with fuzzy, sound-alike word scoring)
/// and moves to wherever the best alignment ends. One good stretch of
/// recognition is enough to catch up after a run of misses, and the bias
/// toward the nearest forward match keeps repeated lines in order.
public final class LyricFollower {
    public struct Tuning: Sendable {
        /// How many of the most recent heard words take part in an alignment.
        public var tail = 10
        public var lookBack = 20
        public var lookAhead = 120
        /// Matching never reaches past this many lyric lines beyond the line
        /// of the last word sung. Choruses repeat, and a good stretch of one
        /// would otherwise jump straight to a later copy of it.
        public var lookAheadLines = 3
        /// Moving on to later lines spends from a reservoir of
        /// `lookAheadLines` lines, which refills at this many lines a
        /// second. So a run of quick jumps can't add up to a dash down the
        /// page, but even very fast singing never runs it dry.
        public var lineRefill = 1.5
        /// Minimum alignment score to move. An exact content word scores 1.4.
        public var threshold = 1.8
        public var expectedBonus = 0.6
        public var forwardCostPerWord = 0.02
        public var backwardCost = 1.5
        public var backwardCostPerWord = 0.1
        /// A jump back only happens once the evidence for it has held this
        /// long (seconds). Brief backward matches are almost always a
        /// mishearing that happens to fit an earlier line.
        public var backtrackDelay: TimeInterval = 5
        /// Backward evidence lapses if nothing supports it for this long.
        public var backtrackLapse: TimeInterval = 4
        public init() {}
    }

    public let words: [String]
    /// The line each word is on, and the end of each line's words.
    private let lineOf: [Int]
    private let lineEnds: [Int]
    public var tuning = Tuning()
    /// Index of the last word sung, or `anchor - 1` before any.
    public private(set) var position: Int
    /// Where following started. Highlighting runs from here to `position`.
    public private(set) var anchor: Int

    private let keys: [WordKey]
    /// keys[i] + keys[i+1], for one heard word covering two sung ones.
    private let pairKeys: [WordKey]
    /// Lines that can be skipped ahead right now, and when that was worked out.
    private var reservoir: Double = .infinity
    private var reservoirTime: TimeInterval?
    private var keyCache: [String: WordKey] = [:]
    /// Word scores against each lyric index, per heard word (or merged
    /// pair). Consecutive updates mostly re-hear the same words, so this
    /// turns most of the alignment into lookups.
    private var scoreCache: [String: [Float]] = [:]
    private var finalized: [String] = []
    private var volatile: [String] = []
    /// Why the last update did what it did, for logging.
    public struct Decision: Sendable, Codable {
        public var best: Int?
        public var score: Double?
        /// The alignment score for staying where we are.
        public var stay: Double?
        /// What happened: moved, held (a jump back that's waiting), weak
        /// (best below threshold), stayed (current spot fits better), empty.
        public var outcome: String
        public var heldSince: TimeInterval?
    }
    public private(set) var decision = Decision(outcome: "none")

    /// A jump back waiting for `backtrackDelay` to pass.
    private var backtrack: (index: Int, since: TimeInterval, last: TimeInterval)?

    /// `lines`: each lyric line's words, as ranges into `words`, in order.
    /// Without them only `lookAhead` limits how far ahead matching goes.
    public init(words: [String], lines: [Range<Int>] = []) {
        self.words = words
        var lineOf = Array(repeating: 0, count: words.count)
        for (n, r) in lines.enumerated() { for i in r where i < words.count { lineOf[i] = n } }
        self.lineOf = lineOf
        self.lineEnds = lines.map(\.upperBound)
        self.keys = words.map { WordKey($0) }
        self.pairKeys = zip(keys, keys.dropFirst()).map { $0 + $1 }
        self.anchor = 0
        self.position = -1
    }

    public convenience init(song: Song) {
        self.init(words: song.words, lines: song.lines.compactMap {
            if case .lyrics(let l) = $0 { return l.wordRange } else { return nil }
        })
    }

    /// What was heard most recently, for display.
    public var heard: String { (finalized.suffix(12) + volatile).joined(separator: " ") }

    /// Start following from `index`, forgetting what was heard before.
    /// `highlightFrom` moves the anchor further back than `index`, so the
    /// words before it count as already sung.
    public func reset(to index: Int, highlightFrom: Int? = nil) {
        let index = max(0, min(index, words.count))
        anchor = min(index, max(0, highlightFrom ?? index))
        position = index - 1
        reservoir = .infinity
        finalized = []
        volatile = []
        backtrack = nil
    }

    /// Feeds one transcriber result. Volatile results replace the previous
    /// volatile result; a final result commits it. Returns whether `position`
    /// moved.
    @discardableResult
    public func receive(_ text: String, isFinal: Bool,
                        at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        let heard = Self.tokenize(text)
        if isFinal {
            finalized += heard
            volatile = []
            if finalized.count > 60 { finalized.removeFirst(finalized.count - 60) }
        } else {
            volatile = heard
        }
        return align(at: time)
    }

    static func tokenize(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "—" }).map(String.init)
    }

    // MARK: Alignment

    private func align(at time: TimeInterval) -> Bool {
        let hyp = Array((finalized + volatile).suffix(tuning.tail)).map(key).filter { !$0.norm.isEmpty }
        let hypPairs = zip(hyp, hyp.dropFirst()).map { $0 + $1 }
        decision = Decision(outcome: "empty")
        guard !hyp.isEmpty, !keys.isEmpty else { return false }
        let lo = max(0, position - tuning.lookBack)
        var hi = min(keys.count, max(position, 0) + tuning.lookAhead)
        let line = self.line(of: position)
        if !lineEnds.isEmpty {
            let elapsed = reservoirTime.map { max(0, time - $0) } ?? 0
            reservoir = min(Double(tuning.lookAheadLines), reservoir + elapsed * tuning.lineRefill)
            reservoirTime = time
            let ahead = Int((reservoir + 1e-9).rounded(.down))
            hi = min(hi, line + ahead < 0 ? 0 : lineEnds[min(lineEnds.count - 1, line + ahead)])
        }
        guard lo < hi else { return false }
        let lyr = Array(keys[lo..<hi])
        let m = hyp.count, n = lyr.count

        // h[i][j]: best local alignment of hyp[..<i] and lyr[..<j].
        // matched[i][j]: the same, but with lyric word j actually matched by
        // a heard word. Only those count as places the singer has reached;
        // otherwise skipping a lyric word (-0.5) next to the expected-word
        // bonus (+0.6) would let the position creep ahead of the singing.
        var h = Array(repeating: Array(repeating: 0.0, count: n + 1), count: m + 1)
        var matched = Array(repeating: Array(repeating: -Double.infinity, count: n + 1), count: m + 1)
        let gapHeard = 0.7      // the recognizer invented a word
        let gapLyric = 0.5      // the recognizer missed a word
        for i in 1...m {
            for j in 1...n {
                var hit = h[i - 1][j - 1] + cached(hyp[i - 1], lo + j - 1, .single)
                if i >= 2 {   // two heard words for one sung: "cat a" "comb"
                    hit = max(hit, h[i - 2][j - 1] + cached(hypPairs[i - 2], lo + j - 1, .heardPair) - 0.2)
                }
                if j >= 2 {   // one heard word for two sung: "gonna" / "going to"
                    hit = max(hit, h[i - 1][j - 2] + cached(hyp[i - 1], lo + j - 2, .sungPair) - 0.2)
                }
                matched[i][j] = hit
                h[i][j] = max(0, hit, h[i - 1][j] - gapHeard, h[i][j - 1] - gapLyric)
            }
        }

        // The alignment must reach (nearly) the newest heard word: that's
        // where the singer is now.
        var bestScore = -Double.infinity, bestIndex = position
        for (i, trailing) in [(m, 0.0), (m - 1, 0.8), (m - 2, 1.6)] where i >= 1 {
            for j in 1...n {
                let index = lo + j - 1
                let d = index - position
                guard d != 0 else { continue }
                var s = matched[i][j] - trailing
                if d > 0 {
                    if d <= 3 { s += tuning.expectedBonus }
                    s -= tuning.forwardCostPerWord * Double(max(0, d - 6))
                } else {
                    s -= tuning.backwardCost + tuning.backwardCostPerWord * Double(-d)
                }
                if s > bestScore { bestScore = s; bestIndex = index }
            }
        }
        // Staying put is the default: moving must beat both the threshold and
        // the evidence for the current position.
        var stay: Double?
        if position >= 0, position < keys.count {
            let j = position - lo + 1
            if j >= 1, j <= n { stay = matched[m][j] }
        }
        decision = Decision(best: bestIndex, score: bestScore.isFinite ? bestScore : nil, stay: stay,
                            outcome: "weak", heldSince: backtrack?.since)
        guard bestScore >= tuning.threshold, bestIndex != position else { return false }
        if let stay, stay >= bestScore + 0.5 { decision.outcome = "stayed"; return false }
        if bestIndex > position {
            backtrack = nil
            reservoir -= Double(self.line(of: bestIndex) - line)
            position = bestIndex
            decision.outcome = "moved"
            decision.heldSince = nil
            return true
        }
        // Backward: hold off until the evidence has persisted, following
        // the singer as they carry on from the earlier spot.
        if let b = backtrack, time - b.last <= tuning.backtrackLapse,
           (b.index - 5)...(b.index + 30) ~= bestIndex {
            backtrack = (bestIndex, b.since, time)
        } else {
            backtrack = (bestIndex, time, time)
        }
        decision.heldSince = backtrack?.since
        guard let b = backtrack, time - b.since >= tuning.backtrackDelay else { decision.outcome = "held"; return false }
        decision.outcome = "moved"
        backtrack = nil
        position = bestIndex
        if position < anchor { anchor = position }
        return true
    }

    /// The line `index` is on; -1 before the first word.
    private func line(of index: Int) -> Int {
        index < 0 || lineOf.isEmpty ? -1 : lineOf[min(index, lineOf.count - 1)]
    }

    private func key(_ word: String) -> WordKey {
        if let k = keyCache[word] { return k }
        let k = WordKey(word)
        if keyCache.count > 2000 { keyCache = [:] }
        keyCache[word] = k
        return k
    }

    private enum Pairing: String { case single = "1", heardPair = "h", sungPair = "s" }

    private func cached(_ heard: WordKey, _ index: Int, _ pairing: Pairing) -> Double {
        let key = pairing.rawValue + heard.text
        if let hit = scoreCache[key]?[index], !hit.isNaN { return Double(hit) }
        let v: Double
        switch pairing {
        case .single: v = score(heard, keys[index])
        case .heardPair: v = score(heard, keys[index], merged: true)
        case .sungPair: v = score(heard, pairKeys[index], merged: true)
        }
        if scoreCache.count > 400, scoreCache[key] == nil { scoreCache = [:] }
        scoreCache[key, default: Array(repeating: .nan, count: keys.count)][index] = Float(v)
        return v
    }

    /// `merged`: one side is two words run together. Those are compared by
    /// spelling only and must be close, because sound keys drop h/w/vowels
    /// and "is" would otherwise pass for "is how".
    private func score(_ heard: WordKey, _ sung: WordKey, merged: Bool = false) -> Double {
        let sim = merged ? heard.spelledSimilarity(to: sung) : heard.similarity(to: sung)
        guard sim >= (merged ? 0.75 : 0.5) else { return -0.9 }
        return (2.0 * sim - 0.6) * sung.weight
    }
}

/// A word reduced for comparison: letters only, plus a sound-alike key.
struct WordKey {
    let norm: [UInt8]
    let sound: [UInt8]
    let weight: Double
    var text: String { String(decoding: norm, as: UTF8.self) }

    init(_ raw: String) {
        self.init(norm: WordKey.normalize(raw))
    }

    private init(norm: [UInt8]) {
        self.norm = norm
        self.sound = WordKey.soundKey(norm)
        let s = String(decoding: norm, as: UTF8.self)
        if WordKey.stopwords.contains(s) { weight = 0.6 }
        else { weight = min(1.0, 0.7 + 0.06 * Double(norm.count)) }
    }

    static func + (a: WordKey, b: WordKey) -> WordKey { WordKey(norm: a.norm + b.norm) }

    func spelledSimilarity(to other: WordKey) -> Double {
        let longest = max(norm.count, other.norm.count)
        guard longest > 0 else { return 0 }
        return 1 - Double(Self.levenshtein(norm, other.norm)) / Double(longest)
    }

    func similarity(to other: WordKey) -> Double {
        if norm == other.norm { return 1 }
        if !sound.isEmpty, sound == other.sound { return 0.85 }
        let longest = max(norm.count, other.norm.count)
        guard longest > 0 else { return 0 }
        let spelled = 1 - Double(Self.levenshtein(norm, other.norm)) / Double(longest)
        let soundLongest = max(sound.count, other.sound.count)
        let sounded = soundLongest == 0 ? 0 :
            1 - Double(Self.levenshtein(sound, other.sound)) / Double(soundLongest)
        // Short words that differ are different words ("and" vs "end" is
        // fine, "a" vs "i" isn't evidence of anything).
        let s = max(spelled, sounded * 0.9)
        return longest <= 2 ? (s >= 1 ? 1 : 0) : s * 0.9
    }

    static let stopwords: Set<String> = [
        "a", "an", "the", "and", "to", "of", "in", "on", "it", "is", "i", "you", "we", "my", "me",
        "that", "but", "or", "for", "at", "be", "so", "as", "oh", "just", "all", "our", "your", "im",
        "its", "this", "with", "was", "are", "they", "he", "she", "her", "his", "do", "no", "yeah",
    ]

    static let numbers = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight",
                          "nine", "ten", "eleven", "twelve"]

    static func normalize(_ raw: String) -> [UInt8] {
        let folded = raw.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        if let n = Int(folded.filter(\.isNumber)), folded.allSatisfy({ $0.isNumber || $0.isPunctuation }),
           n < numbers.count {
            return Array(numbers[n].utf8)
        }
        return folded.unicodeScalars.compactMap { u in
            let v = u.value
            if (97...122).contains(v) || (48...57).contains(v) { return UInt8(v) }
            return nil
        }
    }

    /// A rough English sound-alike key: first letter, then consonant classes
    /// with vowels and repeats dropped (so "styrofoam" ~ "stirofome").
    static func soundKey(_ w: [UInt8]) -> [UInt8] {
        guard let first = w.first else { return [] }
        var s = String(decoding: w, as: UTF8.self)
        for (a, b) in [("ph", "f"), ("gh", ""), ("ck", "k"), ("wh", "w"), ("kn", "n"), ("wr", "r"),
                       ("tch", "ch"), ("sch", "sk"), ("x", "ks"), ("q", "k"), ("z", "s"),
                       ("ce", "se"), ("ci", "si"), ("cy", "sy"), ("c", "k"), ("dg", "j"), ("v", "f")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        let vowels = Set("aeiouyhw".utf8)
        var out: [UInt8] = [first]
        for c in s.utf8.dropFirst() where !vowels.contains(c) {
            if out.last != c { out.append(c) }
        }
        return out
    }

    static func levenshtein(_ a: [UInt8], _ b: [UInt8]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count), cur = prev
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}
