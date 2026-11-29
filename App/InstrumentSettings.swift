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
    var mode: Mode = .recommended { didSet { save() } }
    /// Custom fingerings, by tuning and chord: a fret per string, nil unplayed.
    private var fingerings: [String: [Int?]] = [:]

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
        var mode: Mode
        var fingerings: [String: [Int?]]
    }

    private var loading = true

    private init() {
        if let data = UserDefaults.standard.data(forKey: "instrument"),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            kind = saved.kind
            customTuning = saved.customTuning
            mode = saved.mode
            fingerings = saved.fingerings
        }
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let saved = Saved(kind: kind, customTuning: customTuning, mode: mode, fingerings: fingerings)
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: "instrument") }
    }
}
