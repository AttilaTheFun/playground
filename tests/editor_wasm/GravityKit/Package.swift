// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GravityKit",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "GravityKit", targets: ["GravityKit"])],
    dependencies: [.package(name: "Shaker", path: "../../..")],
    targets: [.target(name: "GravityKit", dependencies: [.product(name: "ShakerEditor", package: "Shaker")])]
)
