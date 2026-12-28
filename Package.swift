// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Shaker",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "ShakerMaterials", targets: ["ShakerMaterials"]),
        .library(name: "ShakerGeometry", targets: ["ShakerGeometry"]),
    ],
    targets: [
        .target(name: "ShakerMaterials", dependencies: ["ShakerGeometry"]),
        .target(name: "ShakerGeometry"),
        .testTarget(name: "ShakerGeometryTests", dependencies: ["ShakerGeometry"], path: "tests/ShakerGeometryTests"),
    ]
)
