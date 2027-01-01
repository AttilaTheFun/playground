// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PhotoTools",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "PhotoTools", targets: ["PhotoTools"])],
    dependencies: [.package(name: "Shaker", path: "../../..")],
    targets: [
        .target(name: "PhotoTools", dependencies: [
            .product(name: "ShakerEditor", package: "Shaker"),
            .product(name: "ShakerMedia", package: "Shaker"),
        ]),
        .testTarget(name: "PhotoToolsTests", dependencies: [
            "PhotoTools",
            .product(name: "ShakerEditor", package: "Shaker"),
            .product(name: "ShakerEditorDescription", package: "Shaker"),
            .product(name: "ShakerMedia", package: "Shaker"),
        ]),
    ]
)
