import Foundation
import ChordyCore

/// Which instrument the fingering page draws, and the fingerings built on
/// it. Saved on the phone only.
@MainActor @Observable
final class InstrumentSettings {
    static let shared = InstrumentSettings()

    enum Kind: String, Codable, CaseIterable { case guitar, ukulele, custom }
    enum Mode: String, Codable { case recommended, custom }

    var kind: Kind = .guitar { didSet { save() } }
    /// The custom instrument's strings; only kept while `kind` is custom.
    var customTuning: [Int]? { didSet { save() } }
    /// Custom fingerings, by tuning and chord: a fret per string, nil unplayed.
    private var fingerings: [String: [Int?]] = [:]
    /// What you last looked at for each chord, by tuning and chord.
    private var choices: [String: Choice] = [:]
    /// Chords you love to play, by ChordTones.key; any instrument.
    private var favorites: Set<String> = []

    /// Recommended shape number `variation`, or your own fingering.
    struct Choice: Codable, Equatable {
        var mode: Mode = .recommended
        var variation = 0
    }

    var tuning: [Int] {
        switch kind {
        case .guitar: Tuning.guitar
        case .ukulele: Tuning.ukulele
        case .custom: customTuning ?? Tuning.guitar
        }
    }

    /// The chord book to use, if the instrument has one.
    var book: ChordLibrary.Instrument? {
        switch kind {
        case .guitar: .guitar
        case .ukulele: .ukulele
        case .custom: nil
        }
    }

    /// Whether the custom instrument is just one of the standard ones, so
    /// leaving it loses nothing.
    var customIsStandard: Bool {
        customTuning == nil || customTuning == Tuning.guitar || customTuning == Tuning.ukulele
    }

    /// Shapes from the chord book, or worked out when there's no book or
    /// it lacks the chord; and whether they came from the book.
    func recommended(for chord: ChordTones) -> ([Voicing], Bool) {
        if let book {
            let shapes = ChordLibrary.shared.voicings(for: chord, on: book)
            if !shapes.isEmpty { return (shapes, true) }
        }
        return (Suggestions.voicings(chord, tuning: tuning), false)
    }

    /// The shape to show for a chord at a glance: whatever you last chose
    /// on its page (your own fingering once you've built one).
    func chart(for chord: ChordTones) -> Voicing? {
        let c = choice(for: chord)
        if c.mode == .custom, let f = fingering(for: chord), f.count == tuning.count { return Voicing(frets: f) }
        let shapes = recommended(for: chord).0
        return shapes.isEmpty ? nil : shapes[min(c.variation, shapes.count - 1)]
    }

    func isFavorite(_ chord: ChordTones) -> Bool { favorites.contains(chord.key) }

    func toggleFavorite(_ chord: ChordTones) {
        if favorites.remove(chord.key) == nil { favorites.insert(chord.key) }
        save()
    }

    func choice(for chord: ChordTones) -> Choice { choices[fingeringKey(chord)] ?? Choice() }

    func setChoice(_ c: Choice, for chord: ChordTones) {
        choices[fingeringKey(chord)] = c == Choice() ? nil : c
        save()
    }

    func fingering(for chord: ChordTones) -> [Int?]? { fingerings[fingeringKey(chord)] }

    func setFingering(_ frets: [Int?], for chord: ChordTones) {
        fingerings[fingeringKey(chord)] = frets.allSatisfy { $0 == nil } ? nil : frets
        save()
    }

    private func fingeringKey(_ chord: ChordTones) -> String {
        tuning.map(String.init).joined(separator: ",") + "|" + chord.key
    }

    // MARK: Saving

    private struct Saved: Codable {
        var kind: Kind
        var customTuning: [Int]?
        var fingerings: [String: [Int?]]
        var choices: [String: Choice]?
        var favorites: Set<String>?
    }

    private var loading = true

    private init() {
        if let data = UserDefaults.standard.data(forKey: "instrument"),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            kind = saved.kind
            customTuning = saved.customTuning
            choices = saved.choices ?? [:]
            favorites = saved.favorites ?? []
            fingerings = saved.fingerings
        }
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let saved = Saved(kind: kind, customTuning: customTuning, fingerings: fingerings, choices: choices, favorites: favorites)
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: "instrument") }
    }
}
