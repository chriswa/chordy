import Foundation
import UIKit

/// One JSON-lines file per song session in Documents/logs, for pulling off
/// the phone afterwards with scripts/pull-logs.sh. `t` is seconds since the
/// song was opened.
final class SessionLog {
    private let handle: FileHandle?
    private let start = ProcessInfo.processInfo.systemUptime
    private let queue = DispatchQueue(label: "chordy.log")
    private let encoder = JSONEncoder()

    init(songID: String) {
        let dir = URL.documentsDirectory.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter.string(from: .now, timeZone: .current,
                                                formatOptions: [.withFullDate, .withTime, .withColonSeparatorInTime])
        let url = dir.appendingPathComponent("\(stamp.replacingOccurrences(of: ":", with: ""))-\(songID).jsonl")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        SessionLog.prune(dir)
    }

    deinit { try? handle?.close() }

    var now: TimeInterval { ProcessInfo.processInfo.systemUptime - start }

    func log(_ event: String, _ fields: [String: Any?] = [:]) {
        var record: [String: Any] = ["t": (now * 1000).rounded() / 1000, "event": event]
        for (k, v) in fields { if let v { record[k] = v } }
        queue.async { [handle] in
            guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
            handle?.write(data + Data("\n".utf8))
        }
    }

    /// Keep the 50 newest sessions.
    private static func prune(_ dir: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for old in files.sorted { $0.lastPathComponent > $1.lastPathComponent }.dropFirst(50) {
            try? FileManager.default.removeItem(at: old)
        }
    }
}
