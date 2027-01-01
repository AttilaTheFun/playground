// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Examples",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "2048", targets: ["Game2048"]),
        .executable(name: "DatePlanner", targets: ["DatePlanner"]),
        .executable(name: "FallingVase", targets: ["FallingVase"]),
        .executable(name: "HackerNews", targets: ["HackerNews"]),
        .executable(name: "LivingRoom", targets: ["LivingRoom"]),
        .executable(name: "LivingTypography", targets: ["LivingTypography"]),
        .executable(name: "MapExplorer", targets: ["MapExplorer"]),
        .executable(name: "MemeCreator", targets: ["MemeCreator"]),
        .executable(name: "PocketWatch", targets: ["PocketWatch"]),
        .executable(name: "Pokedex", targets: ["Pokedex"]),
        .executable(name: "Slalom", targets: ["Slalom"]),
    ],
    dependencies: [
        .package(url: "https://github.com/AttilaTheFun/shaker.git", exact: "0.74.1"),
    ],
    targets: [
        .target(
            name: "ScenePlayer",
            dependencies: [
                .product(name: "ShakerGeometry", package: "shaker"),
                .product(name: "ShakerMaterials", package: "shaker"),
                .product(name: "ShakerScene", package: "shaker"),
                .product(name: "ShakerRendering", package: "shaker"),
            ]),
        .executableTarget(
            name: "LivingRoom",
            dependencies: [
                "ScenePlayer",
                .product(name: "Furniture", package: "shaker"),
                .product(name: "ShakerGeometry", package: "shaker"),
                .product(name: "ShakerMaterials", package: "shaker"),
                .product(name: "ShakerScene", package: "shaker"),
                .product(name: "ShakerRendering", package: "shaker"),
            ]),
        .executableTarget(
            name: "PocketWatch",
            dependencies: [
                "ScenePlayer",
                .product(name: "ShakerAnimation", package: "shaker"),
                .product(name: "ShakerGeometry", package: "shaker"),
                .product(name: "ShakerMaterials", package: "shaker"),
                .product(name: "ShakerScene", package: "shaker"),
            ]),
        .executableTarget(
            name: "FallingVase",
            dependencies: [
                "ScenePlayer",
                .product(name: "Physics", package: "shaker"),
                .product(name: "Destruction", package: "shaker"),
                .product(name: "ShakerGeometry", package: "shaker"),
                .product(name: "ShakerMaterials", package: "shaker"),
                .product(name: "ShakerScene", package: "shaker"),
            ]),
        .executableTarget(name: "Slalom"),
        .executableTarget(name: "Game2048"),
        .executableTarget(name: "Pokedex"),
        .executableTarget(name: "MapExplorer"),
        .executableTarget(name: "HackerNews"),
        .executableTarget(name: "DatePlanner"),
        .executableTarget(name: "LivingTypography"),
        .executableTarget(name: "MemeCreator"),
        .testTarget(name: "SlalomGameTests", dependencies: ["Slalom"]),
        .testTarget(
            name: "SceneTests",
            dependencies: [
                "LivingRoom", "PocketWatch", "FallingVase",
                .product(name: "ShakerRendering", package: "shaker"),
            ]),
    ]
)
