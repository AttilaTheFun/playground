// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PixelBadge",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "PixelBadge", targets: ["PixelBadge"])],
    dependencies: [
        .package(name: "Shaker", path: "../../.."),
        .package(path: "../MosaicKit"),
    ],
    targets: [
        .target(name: "PixelBadge", dependencies: [
            .product(name: "ShakerEditor", package: "Shaker"),
            .product(name: "MosaicKit", package: "MosaicKit"),
        ]),
        .testTarget(name: "PixelBadgeTests", dependencies: ["PixelBadge"]),
    ]
)
