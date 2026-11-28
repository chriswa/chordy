import SwiftUI
import ChordyCore

enum Route: Hashable {
    case song(String)
    case add
}

@main
struct ChordyApp: App {
    @State private var store = SongStore()
    @State private var path: [Route] = []

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $path) {
                SongListView(store: store)
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .song(let id): SongLoaderView(store: store, id: id)
                        case .add: AddSongView(store: store)
                        }
                    }
            }
            #if DEBUG
            // `-open <song id>` opens a song at launch, for screenshots.
            .onAppear {
                let args = ProcessInfo.processInfo.arguments
                if let i = args.firstIndex(of: "-open"), i + 1 < args.count { path = [.song(args[i + 1])] }
            }
            #endif
        }
    }
}

/// Fetches a song (or uses the saved copy) and shows it.
struct SongLoaderView: View {
    let store: SongStore
    let id: String
    @State private var song: Song?
    @State private var error: String?

    var body: some View {
        Group {
            if let song {
                SongView(song: song)
            } else if let error {
                ContentUnavailableView("Couldn't load the song", systemImage: "wifi.exclamationmark",
                                       description: Text(error))
            } else {
                ProgressView()
            }
        }
        .task {
            do { song = try await store.song(id) } catch { self.error = error.localizedDescription }
        }
    }
}
