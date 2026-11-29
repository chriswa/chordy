import SwiftUI
import ChordyCore

enum Route: Hashable {
    case song(String)
    case add
    case chords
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
                        case .chords: ChordListView()
                        }
                    }
            }
            #if DEBUG
            // `-open <song id>` opens a song at launch, for screenshots.
            .onAppear {
                let args = ProcessInfo.processInfo.arguments
                if let i = args.firstIndex(of: "-open"), i + 1 < args.count { path = [.song(args[i + 1])] }
                if args.contains("-chords") { path = [.chords] }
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
                ContentUnavailableView("Can't reach the Mac", systemImage: "wifi.exclamationmark",
                                       description: Text("Retrying… (\(error))"))
            } else {
                ProgressView()
            }
        }
        .task {
            // No saved copy and no Mac: keep trying every second.
            while song == nil, !Task.isCancelled {
                do { song = try await store.song(id); error = nil }
                catch {
                    self.error = error.localizedDescription
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }
}
