// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ReadingRoom",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.executable(name: "ReadingRoom", targets: ["ReadingRoom"])],
    dependencies: [.package(name: "Shaker", path: "../../..")],
    targets: [
        .executableTarget(
            name: "ReadingRoom",
            dependencies: [
                .product(name: "Furniture", package: "Shaker"),
                .product(name: "ShakerScene", package: "Shaker"),
                .product(name: "ShakerDocument", package: "Shaker"),
                .product(name: "ShakerMaterials", package: "Shaker"),
                .product(name: "ShakerRendering", package: "Shaker"),
                .product(name: "ShakerOffline", package: "Shaker"),
                .product(name: "Physics", package: "Shaker"),
                .product(name: "Destruction", package: "Shaker"),
            ]),
        .testTarget(name: "ReadingRoomTests", dependencies: ["ReadingRoom"]),
    ])
