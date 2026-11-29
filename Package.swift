// swift-tools-version: 6.0
import PackageDescription

// ChordyCore is everything that doesn't need a phone: the song format, chord
// transposition, and the lyric follower. `swift test` runs it on the Mac.
let package = Package(
    name: "ChordyCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "ChordyCore", targets: ["ChordyCore"])],
    targets: [
        .target(name: "ChordyCore", resources: [.copy("Resources/chords.json"), .copy("Resources/chords-db-LICENSE.txt")]),
        .testTarget(name: "ChordyCoreTests", dependencies: ["ChordyCore"]),
    ]
)
