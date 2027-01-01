// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MosaicKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "MosaicKit", targets: ["MosaicKit"])],
    dependencies: [.package(name: "Shaker", path: "../../..")],
    targets: [
        .target(name: "MosaicKit", dependencies: [.product(name: "ShakerEditor", package: "Shaker")]),
        .testTarget(name: "MosaicKitTests", dependencies: ["MosaicKit"]),
    ]
)
