// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Deckhand",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DeckhandCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Deckhand", dependencies: ["DeckhandCore"]),
        .executableTarget(name: "deckhand-check", dependencies: ["DeckhandCore"]),
    ]
)
