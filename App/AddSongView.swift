import SwiftUI

/// Search for a song (Claude on the Mac does the searching) and pick one to
/// add. Adding happens in the background; the song list shows it loading.
struct AddSongView: View {
    let store: SongStore
    @State private var query = ""
    @State private var results: [SongStore.SearchResult]?
    @State private var searching: Task<Void, Never>?
    @State private var status: SongStore.Search?
    @State private var error: String?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Song title, maybe the artist", text: $query)
                        .focused($focused)
                        .submitLabel(.search)
                        .onSubmit(search)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { clear() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain)
                    }
                }
                Button("Search", action: search)
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || searching != nil)
            }
            if searching != nil {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(status?.step ?? "Asking the Mac…").foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                            .animation(.easeInOut(duration: 0.2), value: status?.step)
                    }
                    .listRowBackground(ProgressFill(progress: status?.progress ?? 0))
                } footer: {
                    Text("Searching usually takes about a minute.")
                }
            } else if let error {
                Section { Text(error).foregroundStyle(.red) }
            } else if let results {
                Section(results.isEmpty ? "Nothing found" : "Tap one to add it") {
                    ForEach(results) { r in
                        Button { add(r) } label: { ResultRow(result: r) }
                            .disabled(r.inLibrary == true)
                    }
                }
            }
        }
        .navigationTitle("Add Song")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focused = true }
        .onDisappear { searching?.cancel() }
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, searching == nil else { return }
        focused = false
        error = nil
        results = nil
        status = nil
        searching = Task {
            defer { searching = nil; status = nil }
            do { results = try await store.search(q) { status = $0 } }
            catch is CancellationError {}
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private func clear() {
        searching?.cancel()
        searching = nil
        query = ""
        results = nil
        error = nil
        focused = true
    }

    private func add(_ r: SongStore.SearchResult) {
        Task {
            do {
                try await store.add(r)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct ResultRow: View {
    let result: SongStore.SearchResult

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(result.title).font(.headline).foregroundStyle(.primary)
            Text(result.artist).font(.subheadline).foregroundStyle(.secondary)
            Text(details).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var details: String {
        var parts: [String] = []
        if result.inLibrary == true { parts.append("Already in your songs") }
        if let source = result.source { parts.append(source) }
        if let v = result.versions, v > 1 { parts.append("\(v) versions") }
        if let votes = result.votes, votes > 0 { parts.append("\(votes.formatted()) votes") }
        return parts.joined(separator: " · ")
    }
}

/// A list row's background that fills from the left as work gets done.
struct ProgressFill: View {
    let progress: Double

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Color(.secondarySystemGroupedBackground)
                Style.chordColor.opacity(0.18)
                    .frame(width: g.size.width * min(max(progress, 0), 1))
            }
        }
        .animation(.easeInOut(duration: 0.6), value: progress)
    }
}
