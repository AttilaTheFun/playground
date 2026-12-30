import Foundation
import ShakerWorkspace
import Testing

private func withManifest(_ manifest: String, _ test: (SwiftPackageFolder) throws -> Void) throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let source = "import PackageDescription\nlet package = Package(name: \"Sample\"" + manifest + ")"
    try Data(source.utf8).write(to: root.appendingPathComponent("Package.swift"))
    let folder = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
    try test(folder)
}

@Test func declaredProductsPrecedeImplicitExecutablesInManifestOrder() throws {
    let manifest = """
    , products: [
        .library(name: "Physics", type: .static, targets: ["Core"]),
        .executable(name: "MyApp", targets: ["Named"]),
    ], targets: [
        .target(name: "Core", resources: [.process("Fixtures")]),
        .executableTarget(name: "Zed"),
        .executableTarget(name: "Named", dependencies: ["Core"]),
        .executableTarget(name: "Alpha"),
        .testTarget(name: "Tests"),
    ]
    """
    try withManifest(manifest) { folder in
        let summary = try #require(folder.summary)
        #expect(summary.products.map(\.id) == ["Physics", "MyApp", "Zed", "Alpha"])
        #expect(summary.products.map(\.kind) == [.library, .executable, .executable, .executable])
        #expect(summary.products.map(\.inferred) == [false, false, true, true])
        #expect(summary.products.map(\.targets) == [["Core"], ["Named"], ["Zed"], ["Alpha"]])
        #expect(summary.executables == ["Alpha", "MyApp", "Zed"])
        #expect(summary.executableTargets["Named"] == nil)
        let paths = ["Sources/Core/Value.swift", "Sources/Core/Fixtures/Example.swift", "Sources/Named/App.swift"]
        #expect(summary.sourcePaths(for: "MyApp", in: paths) == [paths[0], paths[2]])
    }
}

@Test func emptyPackagesAndLibrariesDoNotInventExecutables() throws {
    for source in ["", ", targets: []", ", products: [], targets: [.target(name: \"Code\")]"] {
        try withManifest(source) { folder in
            #expect(folder.summary?.products == [])
        }
    }
    let library = """
    , products: [.library(name: "Codec", targets: ["Code"])], targets: [
        .systemLibrary(name: "CZlib", providers: [.apt(["zlib1g-dev"])]),
        .target(name: "Code", dependencies: ["CZlib"]),
    ]
    """
    try withManifest(library) { folder in
        let summary = try #require(folder.summary)
        #expect(summary.products.map(\.kind) == [.library])
        #expect(summary.executables.isEmpty)
        #expect(summary.sourcePaths(for: "Codec", in: ["Sources/CZlib/C.swift", "Sources/Code/Core.swift"])
            == ["Sources/Code/Core.swift"])
    }
    for invalid in [
        library.replacingOccurrences(of: ".library", with: ".executable"),
        ", targets: [.executableTarget(name: \"App\", dependencies: [\"Missing\"])]",
        ", targets: [.executableTarget(name: \"Dup\"), .executableTarget(name: \"Dup\")]",
    ] {
        try withManifest(invalid) { folder in #expect(folder.summary == nil) }
    }
}

private let withDependencies = """
, dependencies: [
    .package(name: "Shaker", path: "../Private"),
    .package(url: "https://example.com/org/Tools.git", revision: "abc123"),
    .package(url: "https://example.com/org/Extra.git", from: "1.2.3"),
], targets: [
    .executableTarget(name: "Game", dependencies: [
        .product(name: "World", package: "Shaker"), .product(name: "Scene", package: "shaker"),
        "Tools",
    ]),
    .testTarget(name: "Tests", dependencies: [
        .product(name: "World", package: "Shaker"), .product(name: "Scene", package: "Tools"),
    ]),
]
"""

@Test func dependenciesExposeRequirementsAndDistinctReferencesWithoutLocations() throws {
    try withManifest(withDependencies) { folder in
        let summary = try #require(folder.summary)
        #expect(summary.dependencies.map(\.identity) == ["Shaker", "Tools", "Extra"])
        #expect(summary.dependencies.map(\.requirement) == ["Local package", "Revision abc123", "From 1.2.3"])
        #expect(summary.dependencies.map(\.products) == [["Scene", "World"], ["Scene", "Tools"], []])
        #expect(summary.targets["Game"]?.dependencies == [])
        #expect(folder.paths == ["Package.swift"])
        let json = String(decoding: try JSONEncoder().encode(summary), as: UTF8.self)
        #expect(!json.contains("example.com") && !json.contains("Private"))
    }
    for invalid in [
        withDependencies.replacingOccurrences(of: "Extra.git", with: "tools.git"),
        withDependencies.replacingOccurrences(of: "revision: \"abc123\"", with: "revision: resolve()"),
        withDependencies.replacingOccurrences(of: "path: \"../Private\"", with: "path: location()"),
    ] {
        try withManifest(invalid) { folder in #expect(folder.summary == nil) }
    }
}

@Test func dependencyBranchesLeaveTheManifestEditableAndCannotBeOpenedAsFiles() throws {
    try withManifest(withDependencies) { folder in
        let paths = folder.paths + ["Sources/Scene.swift", "Shaker/Package.swift"]
        let tree = ProjectTreeItem.tree(paths: paths, inventory: folder.inventory, summary: folder.summary)
        let manifest = try #require(tree.first)
        #expect(manifest.isManifest && manifest.isSource && manifest.path == "Package.swift")
        #expect(try folder.open(manifest.path).file.lastPathComponent == "Package.swift")
        let packages = try #require(manifest.children)
        #expect(packages.map(\.name) == ["Shaker", "Tools", "Extra"])
        #expect(packages.map(\.detail) == ["Local package", "Revision abc123", "From 1.2.3"])
        #expect(packages[0].children?.map(\.name) == ["Scene", "World"])
        #expect(packages[2].children == nil)
        let nodes = packages + packages.flatMap { $0.children ?? [] }
        #expect(Set(nodes.map(\.id)).count == nodes.count)
        for node in nodes {
            #expect(node.isDependency && !node.isResource && !node.isSource && !node.isManifest)
            #expect(node.id.hasPrefix("/"))
            #expect(throws: ProjectError.unsafeFile) { try folder.open(node.path) }
            #expect(throws: ProjectError.unsafeFile) { try folder.directory.location(ofResource: node) }
        }
        let nested = try #require(tree.first { $0.name == "Shaker" }?.children?.first)
        #expect(nested.isManifest && nested.children == nil && nested.path == "Shaker/Package.swift")
        #expect(ProjectTreeItem.tree(paths: ["Other.swift"], summary: folder.summary).count == 1)

        for text in ["Scene", "123", "local", "tools", "missing"] {
            #expect(ProjectTreeItem.filtered(tree, filter: text)
                == ProjectTreeItem.tree(paths: paths, summary: folder.summary, filter: text))
        }
        let filtered = ProjectTreeItem.filtered(tree, filter: "Scene")
        #expect(filtered.map(\.path) == ["Package.swift", "Sources"])
        let matches = try #require(filtered.first?.children)
        #expect(matches.map(\.id) == packages.prefix(2).map(\.id))
        #expect(matches.allSatisfy { $0.isDependency && $0.children?.map(\.name) == ["Scene"] })
        #expect(matches[0].children?.first?.id != matches[1].children?.first?.id)
        #expect(matches[1].detail == packages[1].detail)
        #expect(filtered.first?.isManifest == true && filtered.last?.children?.first?.isSource == true)
    }
}
