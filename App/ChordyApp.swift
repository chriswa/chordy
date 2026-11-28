import SwiftUI
import ChordyCore

@main
struct ChordyApp: App {
    @State private var library = SongLibrary()
    @State private var path: [Song] = []

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $path) {
                SongListView(library: library)
                    .navigationDestination(for: Song.self) { SongView(song: $0) }
            }
            #if DEBUG
            // `-open <song id>` opens a song at launch, for screenshots.
            .onAppear {
                let args = ProcessInfo.processInfo.arguments
                if let i = args.firstIndex(of: "-open"), i + 1 < args.count,
                   let song = library.songs.first(where: { $0.id == args[i + 1] }) {
                    path = [song]
                }
            }
            #endif
        }
    }
}
