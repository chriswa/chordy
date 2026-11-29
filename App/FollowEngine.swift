import Foundation
import CoreGraphics
import ChordyCore

/// Runs the lyric follower off the main thread, so matching never costs the
/// UI a frame.
actor FollowEngine {
    struct Update: Sendable {
        let generation: Int
        let from: Int
        let moved: Bool
        let position: Int
        let anchor: Int
        let heard: [LyricFollower.HeardWord]
        let decision: LyricFollower.Decision
    }

    private let follower: LyricFollower
    private var generation = 0

    init(song: Song) { follower = LyricFollower(song: song) }

    func receive(_ text: String, isFinal: Bool, at time: TimeInterval) -> Update {
        let from = follower.position
        let moved = follower.receive(text, isFinal: isFinal, at: time)
        return Update(generation: generation, from: from, moved: moved, position: follower.position,
                      anchor: follower.anchor, heard: follower.heardWords, decision: follower.decision)
    }

    func reach(at time: TimeInterval) -> Int { follower.reach(at: time) }

    /// Results computed before a reset come back with an older generation,
    /// and the view drops them.
    func reset(to word: Int, highlightFrom: Int?, generation: Int) {
        self.generation = generation
        follower.reset(to: word, highlightFrom: highlightFrom)
    }
}

/// What the recognizer heard, kept apart from the song view's state so the
/// status line can update on every result without re-rendering the song.
@MainActor @Observable
final class HeardText {
    private(set) var words: [LyricFollower.HeardWord] = []
    /// How far the ticker has run: the width of every word that has
    /// dropped off its front.
    private(set) var dropped: CGFloat = 0
    /// Each shown word's width, measured by the ticker.
    @ObservationIgnored var widths: [Int: CGFloat] = [:]
    static let spacing: CGFloat = 4

    func set(_ new: [LyricFollower.HeardWord]) {
        let first = new.first?.id ?? .max
        for w in words where w.id < first {
            dropped += (widths[w.id] ?? 0) + Self.spacing
            widths[w.id] = nil
        }
        words = new
    }
}
