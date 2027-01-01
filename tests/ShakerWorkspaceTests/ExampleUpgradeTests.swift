import Foundation
import ShakerWorkspace
import Testing

// Write the actual prior container/marker shapes directly, so a new installer
// cannot accidentally turn these tests into upgrades from its own version.
private let examples072 = [
    "BundledProjects/.shaker-examples": "",
    "BundledProjects/Examples/Package.swift": "// my rewritten manifest",
    "BundledProjects/Examples/Slalom/Main.swift": "// a custom course",
    "BundledProjects/Examples/Slalom/Sources/Slalom/SlalomApp.swift": "// start",
    "BundledProjects/Examples/Slalom/Sources/SlalomGame/SlalomScene.swift": "// my scene",
    "BundledProjects/Examples/Slalom/Tests/SlalomGameTests/SlalomTests.swift": "// test",
    "BundledProjects/Examples/ReadingRoom/Sources/ReadingRoom/Scene.swift": "// my furniture",
    "BundledProjects/Examples/ReadingRoom/Sources/ReadingRoom/main.swift": "// entry",
]

private let dependency073 = #".package(url: "https://github.com/AttilaTheFun/shaker.git", exact: "0.73.1")"#

private let examples073 = [
    "Package.swift": """
    import PackageDescription
    let package = Package(name: "Examples", dependencies: [\(dependency073)], targets: [
        .executableTarget(name: "Slalom"),
        .executableTarget(name: "ReadingRoom", dependencies: [.product(name: "Furniture", package: "shaker")])
    ])
    """,
    "Sources/Slalom/SlalomApp.swift": "// @main",
    "Sources/Slalom/Course.swift": "// course",
    "Sources/Slalom/SlalomScene.swift": "// scene",
    "Sources/ReadingRoom/ReadingRoomApp.swift": "// @main",
    "Sources/ReadingRoom/ReadingRoomView.swift": "// view",
    "Sources/ReadingRoom/Scene.swift": "// scene",
]

private func installed(_ fixture: [String: String], test: (URL) throws -> Void) throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? files.removeItem(at: root) }
    for (path, text) in fixture {
        let item = root.appendingPathComponent(path)
        try files.createDirectory(at: item.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: item)
    }
    try test(root)
    for (path, text) in fixture {
        #expect(try Data(contentsOf: root.appendingPathComponent(path)) == Data(text.utf8))
    }
}

@Test(arguments: [false, true])
func native073ProjectsKeepTheirOriginalPinAndEditsAcrossUpgrade(from072: Bool) throws {
    try installed(from072 ? examples072 : [:]) { root in
        let examples = try #require(try ExampleLibrary.install(in: root) { examples073 })
        let scene = "Sources/ReadingRoom/Scene.swift"
        let course = "Sources/Slalom/Course.swift"
        let products: [(String, URL, String)] = [
            ("Slalom", examples, course), ("ReadingRoom", examples, scene)
        ]
        for edited in [false, true] {
            #expect(try ExampleLibrary.install(in: root) { [:] } == examples)
            for (product, directory, path) in products {
                let original = examples073
                let folder = try #require(try SwiftPackageFolder(opening: directory))
                #expect(folder.summary?.dependencies.first?.matches(url: BundledShaker.shakerURL, exact: "0.73.1") == true)
                let saved = try #require(original[path])
                let edit = Data((saved + "\n// my changes\r\n").utf8)
                #expect(edit != Data(saved.utf8))
                // Preservation belongs to the project store. Opening a file
                // never substitutes a bundled product or upgrades a dependency.
                #expect(folder.summary?.executables.contains(product) == true)
                #expect(try folder.open(path).original == (edited ? edit : Data(saved.utf8)))
                if !edited { try edit.write(to: directory.appendingPathComponent(path)) }
            }
        }
    }
}

@Test func oldExamplesRemainAnIndependentEditablePackage() throws {
    try installed(examples072) { root in
        let examples = try #require(try ExampleLibrary.install(in: root) { examples073 })
        #expect(examples.path == root.appendingPathComponent("BundledProjects-073/Examples").path)
        #expect(try ExampleLibrary.previous(in: root)?.path == root.appendingPathComponent("BundledProjects/Examples").path)
        #expect(try SwiftPackageFolder(opening: examples)?.paths.sorted() == examples073.keys.sorted())
        try ExampleLibrary.delete(in: root)
        #expect(try ExampleLibrary.install(in: root) { [:] } == nil)
        #expect(try ExampleLibrary.previous(in: root) == nil)
        #expect(try ExampleLibrary.restore(in: root) { examples073 } == examples)
        #expect(try ExampleLibrary.previous(in: root) != nil)
    }
}

@Test func legacyRemovalRequiresExplicitRestore() throws {
    let hidden = ["BundledProjects/.shaker-examples": ""]
    try installed(hidden) { root in
        let deleted = try ExampleLibrary.install(in: root) { [:] }
        #expect(deleted == nil)
        let examples = try ExampleLibrary.restore(in: root) { examples073 }
        #expect(try ExampleLibrary.install(in: root) { [:] } == examples)
        #expect(try ExampleLibrary.previous(in: root) == nil)
    }
}

@Test func unrecognizedLayoutsRequireAnExplicitFreshCopy() throws {
    try installed(["BundledProjects/.shaker-examples": "", "BundledProjects/Examples/MyFile.swift": "personal"]) { root in
        let original = try #require(try ExampleLibrary.install(in: root) { [:] })
        #expect(try ExampleLibrary.previous(in: root) == nil)
        #expect(try ExampleLibrary.restore(in: root) { examples073 } != original)
        #expect(try ExampleLibrary.previous(in: root) == original)
    }
}

@Test func occupiedUpgradeDirectoriesAreNeverAdopted() throws {
    let files = FileManager.default
    try installed(examples072) { root in
        let other = root.appendingPathComponent("BundledProjects-073")
        try files.createDirectory(at: other, withIntermediateDirectories: false)
        #expect(throws: ProjectError.unsafeFile) { try ExampleLibrary.install(in: root) { examples073 } }
        #expect(throws: ProjectError.unsafeFile) { try ExampleLibrary.delete(in: root) }
        #expect(try files.contentsOfDirectory(atPath: other.path).isEmpty)
    }
}

@Test func currentInstallWithUserAddedCopiesOfLegacyFilesStaysCurrent() throws {
    try installed([:]) { root in
        let current = try #require(try ExampleLibrary.install(in: root) { examples073 })
        let old = current.appendingPathComponent("Slalom/Main.swift")
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("// user edit".utf8).write(to: old)
        #expect(try ExampleLibrary.install(in: root) { [:] } == current)
        #expect(try ExampleLibrary.restore(in: root) { [:] } == current)
        #expect(try ExampleLibrary.previous(in: root) == nil)
    }
}

@Test func installingExamplesLeavesPreviousStandaloneCheckoutsAndSavesAlone() throws {
    // Exercise the actual 0.74.1 location, including a user-edited file.
    let checkout = "BundledOrbit/Orbit"
    let source = "Orbit/OrbitApp.swift"
    let legacy = [
        "BundledOrbit/.shaker-orbit": "visible\n",
        checkout + "/Package.swift": """
        import PackageDescription
        let package = Package(name: "Orbit", dependencies: [
            .package(url: "https://github.com/AttilaTheFun/shaker.git", exact: "0.74.1")
        ], targets: [.executableTarget(name: "Orbit", path: "Orbit")])
        """,
        checkout + "/" + source: "// my saved edit",
        checkout + "/Flight.orbit": "saved flight",
    ]
    try installed(legacy) { root in
        let archive = try ProjectExport.zip(ProjectTemplate.app.files(named: "Examples"))
        let installed = try ProjectBundle.installOnce(in: root) { archive }
        #expect(try ProjectBundle.installOnce(in: root) { throw ProjectError.missing } == installed)
        _ = try ExampleLibrary.install(in: root) { examples073 }
        try ExampleLibrary.delete(in: root)
        _ = try ExampleLibrary.restore(in: root) { examples073 }
        let folder = try #require(try SwiftPackageFolder(opening: root.appendingPathComponent(checkout)))
        #expect(folder.openingSource(for: "Orbit") == source)
        let program = try ProjectProgram(package: folder, product: "Orbit", file: nil)
        #expect(program.sources[source] == Data("// my saved edit".utf8))
    }
}

@Test func anEditedLegacyPackageCanMoveWithoutBeingReplaced() throws {
    try installed(examples072) { root in
        let files = FileManager.default
        let previous = root.appendingPathComponent("BundledProjects/Examples")
        let moved = root.appendingPathComponent("User copy")
        #expect(throws: ProjectError.conflict) {
            try ExampleLibrary.install(in: root) {
                do { try files.moveItem(at: previous, to: moved) } catch { Issue.record(error) }
                return examples073
            }
        }
        #expect(try ExampleLibrary.install(in: root) { [:] } == nil)
        try files.moveItem(at: moved, to: previous)
        #expect(try files.contentsOfDirectory(atPath: root.path) == ["BundledProjects"])
    }
}
