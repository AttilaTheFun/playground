// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Shaker",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "ShakerGLTF", targets: ["ShakerGLTF"]),
        .library(name: "ShakerLive", targets: ["ShakerLive"]),
        .library(name: "ShakerDocument", targets: ["ShakerDocument"]),
        .library(name: "ShakerAnimation", targets: ["ShakerAnimation"]),
        .library(name: "ShakerExamples", targets: ["ShakerExamples"]),
        .library(name: "ShakerOffline", targets: ["ShakerOffline"]),
        .library(name: "ShakerRendering", targets: ["ShakerRendering"]),
        .library(name: "Destruction", targets: ["Destruction"]),
        .library(name: "Physics", targets: ["Physics"]),
        .library(name: "ShakerScene", targets: ["ShakerScene"]),
        .library(name: "ShakerMaterials", targets: ["ShakerMaterials"]),
        .library(name: "ShakerGeometry", targets: ["ShakerGeometry"]),
    ],
    targets: [
        .testTarget(name: "ShakerGLTFTests", dependencies: ["ShakerGeometry", "ShakerScene", "ShakerAnimation", "ShakerExamples", "ShakerGLTF"], path: "tests/ShakerGLTFTests"),
        .target(name: "ShakerGLTF", dependencies: ["ShakerGeometry", "ShakerMaterials", "ShakerScene", "ShakerAnimation", "ShakerRendering"]),
        .testTarget(name: "ShakerLiveTests", dependencies: ["ShakerGeometry", "ShakerScene", "ShakerDocument", "ShakerLive"], path: "tests/ShakerLiveTests"),
        .target(name: "ShakerLive", dependencies: ["ShakerGeometry", "ShakerScene", "ShakerDocument"]),
        .testTarget(name: "ShakerDocumentTests", dependencies: ["ShakerGeometry", "ShakerScene", "ShakerMaterials", "ShakerAnimation", "ShakerDocument", "Physics"], path: "tests/ShakerDocumentTests"),
        .target(name: "ShakerDocument", dependencies: ["ShakerGeometry", "ShakerScene", "ShakerAnimation"]),
        .target(name: "ShakerAnimation", dependencies: ["ShakerGeometry", "ShakerScene", "ShakerMaterials"]),
        .testTarget(name: "ShakerRenderingTests", dependencies: ["ShakerGeometry", "ShakerScene", "ShakerMaterials", "ShakerRendering", "ShakerOffline", "ShakerExamples", "Physics"], path: "tests/ShakerRenderingTests"),
        .target(name: "ShakerExamples", dependencies: ["ShakerGeometry", "ShakerMaterials", "ShakerScene", "Physics", "Destruction"]),
        .target(name: "ShakerOffline", dependencies: ["ShakerGeometry", "ShakerScene", "ShakerMaterials", "ShakerRendering"]),
        .target(name: "ShakerRendering", dependencies: ["ShakerGeometry", "ShakerMaterials", "ShakerScene"]),
        .testTarget(name: "DynamicsTests", dependencies: ["Physics", "Destruction", "ShakerGeometry", "ShakerScene"], path: "tests/DynamicsTests"),
        .target(name: "Destruction", dependencies: ["Physics", "ShakerScene", "ShakerGeometry"]),
        .target(name: "Physics", dependencies: ["ShakerGeometry", "ShakerScene"]),
        .testTarget(name: "ShakerSceneTests", dependencies: ["ShakerGeometry", "ShakerMaterials", "ShakerScene"], path: "tests/ShakerSceneTests"),
        .target(name: "ShakerScene", dependencies: ["ShakerGeometry", "ShakerMaterials"]),
        .target(name: "ShakerMaterials", dependencies: ["ShakerGeometry"]),
        .target(name: "ShakerGeometry"),
        .testTarget(name: "ShakerGeometryTests", dependencies: ["ShakerGeometry"], path: "tests/ShakerGeometryTests"),
    ]
)
