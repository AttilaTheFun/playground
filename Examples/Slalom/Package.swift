// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Slalom",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "Slalom", targets: ["Slalom"]),
    ],
    targets: [
        // SwiftPM classifies a target containing Main.swift as executable.
        // Keep the player's source and the SwiftUI entry point together.
        .executableTarget(
            name: "Slalom", path: ".",
            exclude: ["Tests", "README.md", "BUILD.bazel", "index.html"],
            sources: ["Main.swift", "Sources"]),
        .testTarget(name: "SlalomGameTests", dependencies: ["Slalom"]),
    ]
)
