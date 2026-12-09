// swift-tools-version: 6.0
import PackageDescription

// TattleBar: see which hosts each AI coding agent contacts.
// No third-party dependencies. Builds with the Command Line Tools alone.
let package = Package(
    name: "TattleBar",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TattleCore", targets: ["TattleCore"]),
        .executable(name: "tattle", targets: ["tattle"]),
        .executable(name: "TattleBar", targets: ["TattleBarApp"]),
    ],
    targets: [
        // Proxy, accounting, rules, storage. Foundation + Network only.
        .target(name: "TattleCore"),
        // `tattle run claude`: starts a command with the proxy variables set.
        .executableTarget(name: "tattle", dependencies: ["TattleCore"]),
        // The menu-bar app. Thin: views and wiring only.
        .executableTarget(name: "TattleBarApp", dependencies: ["TattleCore"]),
        .testTarget(name: "TattleCoreTests", dependencies: ["TattleCore"]),
    ],
    swiftLanguageModes: [.v5]
)
