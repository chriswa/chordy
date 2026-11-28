import Foundation
import ChordyCore

/// The songs bundled from the repo's Songs/ folder. Adding a song means
/// adding a .cho file and redeploying (see /add-song).
@Observable
final class SongLibrary {
    let songs: [Song]

    init(bundle: Bundle = .main) {
        let urls = bundle.urls(forResourcesWithExtension: "cho", subdirectory: "Songs") ?? []
        songs = urls.compactMap { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return ChordPro.parse(text, id: url.deletingPathExtension().lastPathComponent)
        }
        .sorted { ($0.title.lowercased(), $0.artist.lowercased()) < ($1.title.lowercased(), $1.artist.lowercased()) }
    }
}

/// Per-song settings, kept on the phone. Observable, so the song list
/// shows a change made on the song screen as soon as you come back.
@Observable
final class SongPrefs {
    static let shared = SongPrefs()
    /// Steps around the circle of fifths, per song; + is clockwise (up a fifth).
    private var fifths: [String: Int]

    private init() {
        fifths = UserDefaults.standard.dictionary(forKey: "fifths") as? [String: Int] ?? [:]
        // Earlier builds stored semitones. 7 × 7 ≡ 1 (mod 12), so k = 7s
        // steps lands on the same key as s semitones.
        var semitones = UserDefaults.standard.dictionary(forKey: "transposes") as? [String: Int] ?? [:]
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() where key.hasPrefix("transpose.") {
            if let t = value as? Int { semitones[String(key.dropFirst("transpose.".count))] = t }
            UserDefaults.standard.removeObject(forKey: key)
        }
        for (id, s) in semitones where fifths[id] == nil {
            let k = ((7 * s) % 12 + 12) % 12
            if k != 0 { fifths[id] = k > 6 ? k - 12 : k }
        }
        UserDefaults.standard.removeObject(forKey: "transposes")
        save()
    }

    func fifths(_ id: String) -> Int { fifths[id] ?? 0 }

    func setFifths(_ value: Int, _ id: String) {
        fifths[id] = value == 0 ? nil : value
        save()
    }

    /// Steps around the circle as a transposition in semitones, 0..<12.
    static func semitones(fifths: Int) -> Int { ((7 * fifths) % 12 + 12) % 12 }

    private func save() { UserDefaults.standard.set(fifths, forKey: "fifths") }
}
