// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Examples",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "Slalom", targets: ["Slalom"]),
        .executable(name: "ReadingRoom", targets: ["ReadingRoom"]),
    ],
    dependencies: [.package(name: "Shaker", path: "..")],
    targets: [
        .executableTarget(
            name: "Slalom",
            path: "Slalom",
            exclude: ["Tests", "Package.swift", "README.md", "BUILD.bazel", "index.html"],
            sources: ["Main.swift", "Sources"]),
        .testTarget(
            name: "SlalomGameTests", dependencies: ["Slalom"],
            path: "Slalom/Tests/SlalomGameTests"),
        .executableTarget(
            name: "ReadingRoom",
            dependencies: [
                .product(name: "Furniture", package: "Shaker"),
                .product(name: "ShakerScene", package: "Shaker"),
                .product(name: "ShakerDocument", package: "Shaker"),
                .product(name: "ShakerMaterials", package: "Shaker"),
                .product(name: "Physics", package: "Shaker"),
                .product(name: "Destruction", package: "Shaker"),
            ],
            path: "ReadingRoom/Sources/ReadingRoom"),
    ]
)
