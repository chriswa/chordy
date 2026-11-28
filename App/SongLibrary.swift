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
/// shows a transpose set on the song screen as soon as you come back.
@Observable
final class SongPrefs {
    static let shared = SongPrefs()
    private var transposes: [String: Int]

    private init() {
        transposes = UserDefaults.standard.dictionary(forKey: "transposes") as? [String: Int] ?? [:]
        // Settings from before this store, one key per song.
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() where key.hasPrefix("transpose.") {
            let id = String(key.dropFirst("transpose.".count))
            if transposes[id] == nil, let t = value as? Int, t != 0 { transposes[id] = t }
            UserDefaults.standard.removeObject(forKey: key)
        }
        save()
    }

    func transpose(_ id: String) -> Int { transposes[id] ?? 0 }

    func setTranspose(_ value: Int, _ id: String) {
        transposes[id] = value == 0 ? nil : value
        save()
    }

    private func save() { UserDefaults.standard.set(transposes, forKey: "transposes") }
}
