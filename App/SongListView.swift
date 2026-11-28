import SwiftUI
import ChordyCore

struct SongListView: View {
    let library: SongLibrary
    @State private var query = ""

    private var filtered: [Song] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return library.songs }
        return library.songs.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        List(filtered) { song in
            NavigationLink(value: song) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.headline)
                    HStack(spacing: 6) {
                        Text(song.artist)
                        let t = SongPrefs.shared.fifths(song.id)
                        if t != 0 { Label(t > 0 ? "+\(t)" : "\(t)", systemImage: "circle.dotted").foregroundStyle(.orange) }
                        if let capo = song.capo { Text("capo \(capo)") }
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
        .overlay {
            if library.songs.isEmpty {
                ContentUnavailableView("No songs", systemImage: "music.note.list",
                                       description: Text("Add some with /add-song in Claude Code."))
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query, prompt: "Title or artist")
        .navigationTitle("Songs")
    }
}
