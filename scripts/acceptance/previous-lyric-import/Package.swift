// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PreviousLyricImport",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", revision: "a27b21e0c81c5bf42049b897a62aaf387e80f279")
    ],
    targets: [
        .target(name: "LyricCore", path: "LyricCore"),
        .target(name: "LyricServices", dependencies: ["LyricCore", .product(name: "Yams", package: "Yams")],
                path: "LyricServices"),
        .executableTarget(name: "Seed", dependencies: ["LyricCore", "LyricServices"], path: "Seed")
    ])
