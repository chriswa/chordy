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

/// Per-song settings, kept on the phone.
enum SongPrefs {
    static func transpose(_ id: String) -> Int { UserDefaults.standard.integer(forKey: "transpose.\(id)") }
    static func setTranspose(_ value: Int, _ id: String) { UserDefaults.standard.set(value, forKey: "transpose.\(id)") }
}
