import SwiftUI
import ChordyCore

struct SongListView: View {
    let store: SongStore
    @State private var query = ""
    @AppStorage("autoListen") private var autoListen = true
    /// The song being dragged by its handle, how far it is from its
    /// current slot, and the drag distance already spent moving slots.
    @State private var dragging: String?
    @State private var dragOffset: CGFloat = 0
    @State private var dragSpent: CGFloat = 0
    @State private var rowHeight: CGFloat = 56

    private var filtered: [SongStore.Entry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return store.songs }
        return store.songs.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        List {
          Section {
            // Songs being added on the Mac, newest first, above the library.
            ForEach(store.jobs) { job in
                JobRow(job: job)
                    .listRowBackground(ProgressFill(progress: job.status == "failed" ? 0 : job.progress ?? 0))
                    .swipeActions {
                        if job.status == "failed" {
                            Button("Dismiss", role: .destructive) { Task { await store.dismiss(job) } }
                        }
                    }
            }
            ForEach(filtered) { song in
                NavigationLink(value: Route.song(song.id)) {
                    HStack(spacing: 12) {
                        if query.isEmpty { handle(song.id) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).font(.headline)
                            Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeight = $0 }
                .offset(y: dragging == song.id ? dragOffset : 0)
                .zIndex(dragging == song.id ? 1 : 0)
                .scaleEffect(dragging == song.id ? 1.03 : 1)
                .shadow(color: .black.opacity(dragging == song.id ? 0.15 : 0), radius: 8, y: 2)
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
          } header: {
            // Above the list, on the page's own background.
            if query.isEmpty {
                NavigationLink(value: Route.add) {
                    Label("Add song", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(.systemBackground))
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Style.chordColor, in: Capsule())
                }
                .buttonStyle(.plain)
                .textCase(nil)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 8)
            }
          }
        }
        .overlay {
            if store.songs.isEmpty && store.jobs.isEmpty {
                ContentUnavailableView("No songs", systemImage: "music.note.list",
                                       description: Text(store.offline ? "Can't reach the Mac." : "Tap Add song to add one."))
            } else if filtered.isEmpty && store.jobs.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .navigationTitle("Chordy")
        .searchable(text: $query, prompt: "Title or artist")
        .refreshable { await store.refresh() }
        .onAppear { Task { await store.refresh() } }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.chords) { FretboardIcon() }
                    .accessibilityLabel("Chords")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Listen when a song opens", systemImage: "mic", isOn: $autoListen)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Settings")
            }
        }
        .toolbarTitleDisplayMode(.inline)
    }
}

extension SongListView {
    /// Drag from here to reorder; the rest of the row still scrolls and
    /// opens the song. Rows below or above swap in each time the song is
    /// dragged past half a row.
    func handle(_ id: String) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.body.weight(.medium))
            .foregroundStyle(.tertiary)
            .frame(width: 28, height: 44)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { v in
                        if dragging != id { dragging = id; dragSpent = 0 }
                        var off = v.translation.height - dragSpent
                        let step = max(rowHeight, 30)
                        while off > step / 2, store.songs.last?.id != id {
                            withAnimation(.snappy(duration: 0.2)) { store.move(id, by: 1) }
                            dragSpent += step; off -= step
                        }
                        while off < -step / 2, store.songs.first?.id != id {
                            withAnimation(.snappy(duration: 0.2)) { store.move(id, by: -1) }
                            dragSpent -= step; off += step
                        }
                        dragOffset = off
                    }
                    .onEnded { _ in
                        withAnimation(.snappy(duration: 0.2)) { dragging = nil; dragOffset = 0 }
                    }
            )
            .sensoryFeedback(.selection, trigger: store.songs.map(\.id))
            .accessibilityLabel("Reorder")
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
                } else if let step = job.step {
                    Text(step).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.2), value: step)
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
