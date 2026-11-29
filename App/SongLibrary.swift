import Foundation
import ChordyCore

/// The song library, served by scripts/server.py on the Mac: over the
/// tailnet, or straight over the local network when this device isn't on
/// it. Each profile (see Profile) has its own songs. Everything fetched is
/// also saved on the device, so songs still open when the Mac can't be
/// reached.
@MainActor @Observable
final class SongStore {
    /// The Mac on the tailnet (CHORDY_SERVER_HOST in Local.xcconfig), then
    /// on the local network (CHORDY_LOCAL_HOST). Whichever answered last is
    /// tried first.
    static let servers: [URL] = {
        func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
        var urls: [URL] = []
        if !info("ChordyServerHost").isEmpty, let u = URL(string: "https://\(info("ChordyServerHost")):8443") { urls.append(u) }
        if !info("ChordyLocalHost").isEmpty, let u = URL(string: "http://\(info("ChordyLocalHost")):8787") { urls.append(u) }
        return urls.isEmpty ? [URL(string: "http://localhost:8787")!] : urls
    }()
    static let token = Bundle.main.object(forInfoDictionaryKey: "ChordyToken") as? String ?? ""
    @ObservationIgnored private var preferred = 0

    struct Entry: Codable, Identifiable, Hashable {
        let id: String
        let title: String
        let artist: String
        let added: Double
    }

    /// A song being added on the Mac.
    struct Job: Codable, Identifiable, Hashable {
        let id: String
        let title: String
        let artist: String
        let status: String          // queued, adding, failed
        let error: String?
        /// What the Mac is doing now, and roughly how far along (0…1).
        let step: String?
        let progress: Double?
    }

    /// A search running on the Mac.
    struct Search: Decodable {
        let id: String
        let status: String          // searching, done, failed
        let step: String?
        let progress: Double?
        let results: [SearchResult]?
        let error: String?
    }

    struct SearchResult: Codable, Identifiable, Hashable {
        let title: String
        let artist: String
        let url: String
        let source: String?
        let votes: Int?
        let versions: Int?
        let inLibrary: Bool?
        var id: String { url }
    }

    private(set) var songs: [Entry] = []
    private(set) var jobs: [Job] = []
    /// The last refresh couldn't reach the server; `songs` is the saved list.
    private(set) var offline = false
    @ObservationIgnored private var polling = false

    private let cache = URL.applicationSupportDirectory.appendingPathComponent("songs", isDirectory: true)

    init() {
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: cache.appendingPathComponent("index.json")),
           let saved = try? JSONDecoder().decode([Entry].self, from: data) {
            songs = ordered(saved)
        }
    }

    // MARK: Order

    /// Your own order of the songs, by id, kept on the phone. Songs not in
    /// it yet (new ones) go at the top, newest first, as the server sends them.
    @ObservationIgnored private var order = Profile.object("songOrder") as? [String] ?? []

    private func ordered(_ list: [Entry]) -> [Entry] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return list.filter { rank[$0.id] == nil }
            + list.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
    }

    /// Moves a song one place up or down from where it is.
    func move(_ id: String, by step: Int) {
        guard let i = songs.firstIndex(where: { $0.id == id }), songs.indices.contains(i + step) else { return }
        songs.swapAt(i, i + step)
        order = songs.map(\.id)
        Profile.set(order, "songOrder")
    }

    func refresh() async {
        struct Listing: Decodable { let songs: [Entry]; let jobs: [Job] }
        do {
            let (data, _) = try await request("songs", timeout: 4)
            let listing = try JSONDecoder().decode(Listing.self, from: data)
            songs = ordered(listing.songs)
            jobs = listing.jobs
            offline = false
            try? JSONEncoder().encode(songs).write(to: cache.appendingPathComponent("index.json"))
            if !jobs.isEmpty { poll() }
        } catch {
            offline = true
            poll()
        }
    }

    func song(_ id: String) async throws -> Song {
        let file = cache.appendingPathComponent("\(id).cho")
        let text: String
        do {
            let (data, _) = try await request("songs/\(id)", timeout: 4)
            text = String(decoding: data, as: UTF8.self)
            try? data.write(to: file)
        } catch {
            guard let saved = try? String(contentsOf: file, encoding: .utf8) else { throw error }
            text = saved
        }
        return ChordPro.parse(text, id: id)
    }

    /// Asks Claude on the Mac to find chord sheets. Takes up to a minute.
    /// Starts a search on the Mac and follows it, reporting each step
    /// until the results are in.
    func search(_ query: String, progress: (Search) -> Void) async throws -> [SearchResult] {
        struct Started: Decodable { let search: Search }
        let (data, _) = try await request("search", body: ["query": query], timeout: 15)
        var search = try JSONDecoder().decode(Started.self, from: data).search
        let id = search.id
        let deadline = Date().addingTimeInterval(330)
        while search.status == "searching" {
            progress(search)
            guard Date() < deadline else { throw ServerError(errorDescription: "The search took too long.") }
            try await Task.sleep(for: .seconds(1))
            let (data, _) = try await request("search/\(id)", timeout: 10)
            search = try JSONDecoder().decode(Search.self, from: data)
        }
        if search.status == "failed" { throw ServerError(errorDescription: search.error ?? "The search failed.") }
        return search.results ?? []
    }

    /// Queues the song to be added; it shows in `jobs` until it's ready.
    func add(_ result: SearchResult) async throws {
        _ = try await request("add", body: ["title": result.title, "artist": result.artist, "url": result.url],
                              timeout: 15)
        await refresh()
        poll()
    }

    /// Deletes the song on the Mac (which commits the deletion) and here.
    /// It leaves the list at once; if the Mac can't be reached, the next
    /// refresh brings it back.
    func delete(_ song: Entry) async {
        songs.removeAll { $0.id == song.id }
        try? FileManager.default.removeItem(at: cache.appendingPathComponent("\(song.id).cho"))
        _ = try? await request("songs/\(song.id)", method: "DELETE", timeout: 10)
        await refresh()
    }

    func dismiss(_ job: Job) async {
        _ = try? await request("jobs/\(job.id)", method: "DELETE", timeout: 10)
        await refresh()
    }

    /// Keeps refreshing: every second while the Mac can't be reached, every
    /// few seconds while songs are being added.
    private func poll() {
        guard !polling else { return }
        polling = true
        Task {
            defer { polling = false }
            repeat {
                try? await Task.sleep(for: .seconds(offline ? 1 : 1.5))
                await refresh()
            } while offline || !jobs.isEmpty
        }
    }

    private func request(_ path: String, method: String? = nil, body: [String: String]? = nil,
                         timeout: TimeInterval) async throws -> (Data, URLResponse) {
        // Try each way to the Mac, starting with the one that worked last.
        // Only failing to connect moves on; an answer from the Mac is final.
        let order = Self.servers.indices.map { (preferred + $0) % Self.servers.count }
        var lastError: Error?
        for i in order {
            var req = URLRequest(url: Self.servers[i].appendingPathComponent(path), timeoutInterval: timeout)
            if let body {
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONEncoder().encode(body)
            }
            if let method { req.httpMethod = method }
            req.setValue(Profile.id, forHTTPHeaderField: "X-Chordy-Profile")
            req.setValue(Self.token, forHTTPHeaderField: "X-Chordy-Token")
            let data: Data, response: URLResponse
            do {
                (data, response) = try await URLSession.shared.data(for: req)
            } catch let error as URLError where error.code != .cancelled && i != order.last {
                lastError = error
                continue
            }
            preferred = i
            return try check(data, response)
        }
        throw lastError ?? ServerError(errorDescription: "Can't reach the Mac.")
    }

    private func check(_ data: Data, _ response: URLResponse) throws -> (Data, URLResponse) {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            struct Failure: Decodable { let error: String }
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            throw ServerError(errorDescription: message ?? "The Mac answered \(http.statusCode).")
        }
        return (data, response)
    }

    struct ServerError: LocalizedError { let errorDescription: String? }
}

/// Per-song settings, kept on the phone. Observable, so the song list
/// shows a change made on the song screen as soon as you come back.
@Observable
final class SongPrefs {
    static let shared = SongPrefs()
    /// Steps around the circle of fifths, per song; + is clockwise (up a fifth).
    private var fifths: [String: Int]

    private init() {
        fifths = Profile.object("fifths") as? [String: Int] ?? [:]
        Profile.onExternalChange { [weak self] in self?.fifths = Profile.object("fifths") as? [String: Int] ?? [:] }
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

    private func save() { Profile.set(fifths, "fifths") }
}
