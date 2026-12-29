// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ReadingRoom",
    platforms: [.macOS(.v13)],
    dependencies: [.package(name: "Shaker", path: "../..")],
    targets: [
        .executableTarget(
            name: "ReadingRoom",
            dependencies: [
                .product(name: "Furniture", package: "Shaker"),
                .product(name: "ShakerScene", package: "Shaker"),
                .product(name: "ShakerDocument", package: "Shaker"),
                .product(name: "ShakerMaterials", package: "Shaker"),
                .product(name: "Physics", package: "Shaker"),
                .product(name: "Destruction", package: "Shaker"),
            ])
    ])
