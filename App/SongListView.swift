import SwiftUI
import ChordyCore

struct SongListView: View {
    let store: SongStore
    @State private var query = ""

    private var filtered: [SongStore.Entry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return store.songs }
        return store.songs.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        List {
            // Songs being added on the Mac, newest first, above the library.
            ForEach(store.jobs) { job in
                JobRow(job: job)
                    .swipeActions {
                        if job.status == "failed" {
                            Button("Dismiss", role: .destructive) { Task { await store.dismiss(job) } }
                        }
                    }
            }
            ForEach(filtered) { song in
                NavigationLink(value: Route.song(song.id)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.headline)
                        Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
                // Swipe left to reveal Delete, then tap it.
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        Task { await store.delete(song) }
                    }
                }
            }
            if store.offline {
                Label("Can't reach the Mac. Showing saved songs.", systemImage: "wifi.slash")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .overlay {
            if store.songs.isEmpty && store.jobs.isEmpty {
                ContentUnavailableView("No songs", systemImage: "music.note.list",
                                       description: Text(store.offline ? "Can't reach the Mac." : "Tap + to add one."))
            } else if filtered.isEmpty && store.jobs.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query, prompt: "Title or artist")
        .refreshable { await store.refresh() }
        .onAppear { Task { await store.refresh() } }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.add) { Image(systemName: "plus") }
                    .accessibilityLabel("Add song")
            }
        }
        .toolbarTitleDisplayMode(.inline)
    }
}

private struct JobRow: View {
    let job: SongStore.Job

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(job.title).font(.headline)
                Text(job.artist).font(.subheadline).foregroundStyle(.secondary)
                if job.status == "failed" {
                    Text("Couldn't add: \(job.error ?? "unknown error")")
                        .font(.caption).foregroundStyle(.red).lineLimit(2)
                }
            }
            Spacer()
            if job.status == "failed" {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.red)
            } else {
                ProgressView()
            }
        }
        .padding(.vertical, 2)
    }
}
