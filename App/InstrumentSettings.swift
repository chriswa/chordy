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
    /// Any change to it starts its favorites over.
    var customTuning: [Int]? {
        didSet {
            if !loading, customTuning != oldValue { favoritesByKind[.custom] = nil }
            save()
        }
    }
    /// Custom fingerings, by tuning and chord: a fret per string, nil unplayed.
    private var fingerings: [String: [Int?]] = [:]
    /// What you last looked at for each chord, by tuning and chord.
    private var choices: [String: Choice] = [:]
    /// Chords you love to play, a list per instrument (one for any custom
    /// tuning): kind → ChordTones.key → the name it was favorited as.
    private var favoritesByKind: [Kind: [String: String]] = [:]
    private var favorites: [String: String] {
        get { favoritesByKind[kind] ?? [:] }
        set { favoritesByKind[kind] = newValue }
    }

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

    /// Switches instrument. Choosing custom starts it from the current
    /// tuning. Leaving a custom instrument that isn't just guitar or
    /// ukulele needs `discard`; without it this returns false and changes
    /// nothing, so the caller can ask first.
    func select(_ k: Kind, discard: Bool = false) -> Bool {
        if k == kind { return true }
        if k == .custom {
            if customTuning == nil { customTuning = tuning }
            kind = .custom
            return true
        }
        if kind == .custom, !customIsStandard, !discard { return false }
        customTuning = nil
        kind = k
        return true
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

    func isFavorite(_ chord: ChordTones) -> Bool { favorites[chord.key] != nil }

    func toggleFavorite(_ chord: ChordTones, name: String) {
        if favorites.removeValue(forKey: chord.key) == nil { favorites[chord.key] = name }
        save()
    }

    /// Favorite chord names, by root from C, then by kind of chord.
    var favoriteNames: [String] {
        func rank(_ name: String) -> (Int, Int, String) {
            let (root, suffix) = ChordExplorer.split(name)
            let r = ChordExplorer.roots.firstIndex(of: root) ?? ChordTones.parse(name)?.root ?? 0
            return (r, ChordExplorer.types.firstIndex { $0.suffix == suffix } ?? 99, suffix)
        }
        return favorites.values.sorted { rank($0) < rank($1) }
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
        var favorites: Set<String>?           // earlier builds: keys only
        var favoriteNames: [String: String]?  // earlier builds: one list
        var favoritesByKind: [Kind: [String: String]]?
    }

    private var loading = true

    private init() {
        load()
        Profile.onExternalChange { [weak self] in self?.load() }
    }

    /// Reads the profile's settings (iCloud; see Profile).
    private func load() {
        loading = true
        defer { loading = false }
        if let data = Profile.object("instrument") as? Data,
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            kind = saved.kind
            customTuning = saved.customTuning
            choices = saved.choices ?? [:]
            if let byKind = saved.favoritesByKind {
                favoritesByKind = byKind
            } else {
                // One shared list from before: every instrument starts with it.
                var shared = saved.favoriteNames ?? [:]
                for key in saved.favorites ?? [] where shared[key] == nil {
                    if let name = ChordExplorer.name(forKey: key) { shared[key] = name }
                }
                for k in Kind.allCases { favoritesByKind[k] = shared }
            }
            fingerings = saved.fingerings
        }
    }

    private func save() {
        guard !loading else { return }
        let saved = Saved(kind: kind, customTuning: customTuning, fingerings: fingerings, choices: choices, favorites: nil, favoriteNames: nil, favoritesByKind: favoritesByKind)
        if let data = try? JSONEncoder().encode(saved) { Profile.set(data, "instrument") }
    }
}
