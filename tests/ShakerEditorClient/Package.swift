// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ShakerEditorClient",
    platforms: [.macOS(.v13), .iOS(.v16)],
    dependencies: [.package(name: "Shaker", path: "../..")],
    targets: [
        .target(name: "Models", dependencies: [.product(name: "ShakerEditor", package: "Shaker")]),
        .testTarget(
            name: "ClientTests",
            dependencies: [
                "Models",
                .product(name: "ShakerEditor", package: "Shaker"),
                .product(name: "ShakerScene", package: "Shaker"),
            ]),
    ]
)
