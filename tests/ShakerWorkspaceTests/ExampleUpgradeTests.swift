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

private let orbitBuild7 = [
    "BundledOrbit/.shaker-orbit": "visible\n",
    "BundledOrbit/Orbit/Package.swift": "// invalid after my edit",
    "BundledOrbit/Orbit/Orbit/OrbitApp.swift": "// app",
    "BundledOrbit/Orbit/Orbit/Abilities/Gravity.swift": "// my midair burst",
    "BundledOrbit/Orbit/Shaker/Package.swift": "// my vendored dependency",
    "BundledOrbit/Orbit/Shaker/Sources/ShakerWorld/World.swift": "// my world",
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

private let gravity073 = """
public func gravityV1(_ speed: Float, _ gravity: Float, _ energy: Float, _ airborne: Float) -> Float {
    return 0
}
"""

private func orbit073() throws -> Data {
    let manifest = """
    import PackageDescription
    let package = Package(name: "Orbit", dependencies: [\(dependency073)], targets: [
        .executableTarget(name: "Orbit", dependencies: [.product(name: "ShakerWorld", package: "shaker")], path: "Orbit")
    ])
    """
    return try JSONEncoder().encode(["Package.swift": manifest, "Orbit/OrbitApp.swift": "// app",
                                     "Orbit/SolarSystem.swift": "// worlds", "Orbit/Abilities/Gravity.swift": gravity073,
                                     "LICENSE": "license", "OrbitCredits.txt": "credits"])
}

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
    let earlier = examples072.merging(orbitBuild7) { first, _ in first }
    try installed(from072 ? earlier : [:]) { root in
        let examples = try #require(try ExampleLibrary.install(in: root) { examples073 })
        let orbit = try OrbitExample.install(in: root, catalog: orbit073)
        let game = try #require(orbit.url)
        let gravity = "Orbit/Abilities/Gravity.swift"
        let scene = "Sources/ReadingRoom/Scene.swift"
        let course = "Sources/Slalom/Course.swift"
        let products: [(ProjectProgram.Example, URL, String)] = [
            (.orbit, game, gravity), (.slalom, examples, course), (.readingRoom, examples, scene)
        ]
        let stock = try OrbitExample.bundledFiles(orbit073())
        for edited in [false, true] {
            #expect(try ExampleLibrary.install(in: root) { [:] } == examples)
            #expect(try OrbitExample.install(in: root) { throw ProjectError.missing } == orbit)
            for (product, directory, path) in products {
                let original = product == .orbit ? stock : examples073
                let folder = try #require(try SwiftPackageFolder(opening: directory))
                let program = try ProjectProgram(package: folder, product: product.rawValue, file: nil)
                #expect(program.example == product)
                #expect(folder.summary?.dependencies.first?.matches(url: OrbitExample.shakerURL, exact: "0.73.1") == true)
                let saved = try #require(original[path])
                let edit = product == .orbit
                    ? Data(saved.replacingOccurrences(of: "return 0", with: "return airborne * 4.0").utf8)
                    : Data((saved + "\n// my changes\r\n").utf8)
                #expect(edit != Data(saved.utf8))
                #expect(program.sources[path] == (edited ? edit : Data(saved.utf8)))
                let changes = program.exampleEdits(comparedTo: original, liveGravity: false)
                #expect((changes?.paths ?? []) == (edited ? [path] : []))
                if product == .orbit {
                    #expect(folder.openingSource(for: "Orbit") == gravity)
                    #expect(program.exampleEdits(comparedTo: original, liveGravity: true) == nil)
                }
                if !edited { try edit.write(to: directory.appendingPathComponent(path)) }
            }
        }
    }
}

@Test func earlierOrbitExplainsHowToCarryAnEditIntoMatchingSources() throws {
    try installed([:]) { root in
        let original = try #require(try OrbitExample.install(in: root, catalog: orbit073).url)
        let gravity = "Orbit/Abilities/Gravity.swift"
        let boost = Data(gravity073.replacingOccurrences(of: "return 0", with: "return airborne * 4.0").utf8)
        try boost.write(to: original.appendingPathComponent(gravity))
        let folder = try #require(try SwiftPackageFolder(opening: original))
        let program = try ProjectProgram(package: folder, product: "Orbit", file: nil)
        let issue = try #require(ProjectProgram.EarlierOrbit(in: folder, product: "Orbit"))
        #expect(issue.localizedDescription.contains("New Project"))
        #expect(issue.localizedDescription.contains("Gravity.swift"))
        #expect(!issue.localizedDescription.contains("Restore"))

        var catalog = try OrbitExample.bundledFiles(orbit073())
        let manifest = try #require(catalog["Package.swift"])
        catalog["Package.swift"] = manifest.replacingOccurrences(of: "0.73.1", with: OrbitExample.shakerVersion)
        catalog["Orbit/Abilities/OrbitDocument.swift"] = "// Added after 0.73"
        for live in [false, true] {
            let edits = try #require(program.exampleEdits(comparedTo: catalog, liveGravity: live))
            #expect(edits.paths.contains(gravity) == !live)
            #expect(edits.notice.contains("New Project"))
            #expect(edits.notice.contains(live ? "gravityV1" : "Gravity.swift"))
            #expect(!edits.notice.contains("OrbitDocument.swift"))
        }

        let copy = try OrbitExample.saveFreshCopy(to: root.appendingPathComponent("New Orbit")) {
            try JSONEncoder().encode(catalog)
        }
        let fresh = try #require(try SwiftPackageFolder(opening: copy))
        #expect(ProjectProgram.EarlierOrbit(in: fresh, product: "Orbit") == nil)
        #expect(try Data(contentsOf: copy.appendingPathComponent(gravity)) == Data(gravity073.utf8))
        #expect(try Data(contentsOf: original.appendingPathComponent(gravity)) == boost)
        #expect(try OrbitExample.install(in: root) { throw ProjectError.missing }.url == original)
    }
}

@Test func examples072AndBuild7OrbitRemainIndependentEditablePackages() throws {
    try installed(examples072.merging(orbitBuild7) { first, _ in first }) { root in
        let examples = try #require(try ExampleLibrary.install(in: root) { examples073 })
        let orbit = try OrbitExample.install(in: root, catalog: orbit073)
        let game = try #require(orbit.url)
        #expect(examples.path == root.appendingPathComponent("BundledProjects-073/Examples").path)
        #expect(game.path == root.appendingPathComponent("BundledOrbit-073/Orbit").path)
        #expect(try ExampleLibrary.previous(in: root)?.path == root.appendingPathComponent("BundledProjects/Examples").path)
        #expect(try OrbitExample.previous(in: root)?.path == root.appendingPathComponent("BundledOrbit/Orbit").path)
        #expect(try SwiftPackageFolder(opening: examples)?.paths.sorted() == examples073.keys.sorted())
        #expect(!FileManager.default.fileExists(atPath: game.appendingPathComponent("Shaker").path))

        let gravity = game.appendingPathComponent("Orbit/Abilities/Gravity.swift")
        let edit = Data("// another edit".utf8)
        try edit.write(to: gravity)
        #expect(try ExampleLibrary.install(in: root) { [:] } == examples)
        #expect(try OrbitExample.install(in: root) { throw ProjectError.missing } == orbit)
        #expect(try OrbitExample.setRemoved(true, in: root) == .removed)
        #expect(try OrbitExample.install(in: root) { throw ProjectError.missing } == .removed)
        #expect(try OrbitExample.previous(in: root) == nil)
        #expect(try OrbitExample.restore(in: root) { throw ProjectError.missing } == orbit)
        #expect(try Data(contentsOf: gravity) == edit)

        try ExampleLibrary.delete(in: root)
        #expect(try ExampleLibrary.install(in: root) { [:] } == nil)
        #expect(try ExampleLibrary.previous(in: root) == nil)
        #expect(try ExampleLibrary.restore(in: root) { examples073 } == examples)
        #expect(try ExampleLibrary.previous(in: root) != nil)
        try FileManager.default.removeItem(at: game)
        #expect(try OrbitExample.install(in: root) { throw ProjectError.missing } == .missing)
        #expect(try OrbitExample.restore(in: root, catalog: orbit073) == orbit)
        #expect(try Data(contentsOf: gravity) == Data(gravity073.utf8))
    }
}

@Test func legacyRemovalRequiresExplicitRestoreEvenWhenOldSourcesStillExist() throws {
    var hidden = orbitBuild7
    hidden["BundledOrbit/.shaker-orbit"] = "removed\n"
    hidden["BundledProjects/.shaker-examples"] = ""
    try installed(hidden) { root in
        #expect(try ExampleLibrary.install(in: root) { [:] } == nil)
        #expect(try OrbitExample.install(in: root) { throw ProjectError.missing } == .removed)
        #expect(try OrbitExample.previous(in: root) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["BundledOrbit", "BundledProjects"])
        let examples = try ExampleLibrary.restore(in: root) { examples073 }
        let orbit = try OrbitExample.restore(in: root, catalog: orbit073)
        #expect(try ExampleLibrary.install(in: root) { [:] } == examples)
        #expect(try OrbitExample.install(in: root) { throw ProjectError.missing } == orbit)
        #expect(try ExampleLibrary.previous(in: root) == nil)
        #expect(try OrbitExample.previous(in: root) != nil)
    }
    try installed(["BundledOrbit/.shaker-orbit": "visible\n"]) { root throws in
        #expect(try OrbitExample.install(in: root) { throw ProjectError.missing } == .missing)
        #expect(try OrbitExample.restore(in: root, catalog: orbit073).url != nil)
        #expect(try OrbitExample.previous(in: root) == nil)
    }
}

@Test func upgradeFailureIsRetryableAndUnrecognizedLayoutsRequireAnExplicitFreshCopy() throws {
    try installed(orbitBuild7) { root throws in
        #expect(throws: ProjectError.unsafeFile) { try OrbitExample.install(in: root) { Data("{}".utf8) } }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["BundledOrbit"])
        #expect(try OrbitExample.install(in: root, catalog: orbit073).url != nil)
        #expect(try OrbitExample.previous(in: root) != nil)
    }
    try installed(["BundledProjects/.shaker-examples": "", "BundledProjects/Examples/MyFile.swift": "personal"]) { root in
        let original = try #require(try ExampleLibrary.install(in: root) { [:] })
        #expect(try ExampleLibrary.previous(in: root) == nil)
        #expect(try ExampleLibrary.restore(in: root) { examples073 } != original)
        #expect(try ExampleLibrary.previous(in: root) == original)
    }
}

@Test func movingTheOldPackageDuringUpgradeCancelsPublication() throws {
    try installed(orbitBuild7) { root in
        let files = FileManager.default
        let previous = root.appendingPathComponent("BundledOrbit/Orbit")
        let moved = root.appendingPathComponent("User's copy")
        #expect(throws: ProjectError.conflict) {
            try OrbitExample.install(in: root) {
                try files.moveItem(at: previous, to: moved)
                return try orbit073()
            }
        }
        #expect(try OrbitExample.install(in: root) { throw ProjectError.missing } == .missing)
        try files.moveItem(at: moved, to: previous)
        #expect(try files.contentsOfDirectory(atPath: root.path) == ["BundledOrbit"])
    }
}

@Test func linkedLegacyLayoutsOrOccupiedUpgradeDirectoriesAreNeverAdopted() throws {
    let files = FileManager.default
    try installed(["BundledOrbit/.shaker-orbit": "visible\n", "BundledOrbit/Orbit/Package.swift": "// old"]) { root in
        let link = root.appendingPathComponent("BundledOrbit/Orbit/Shaker")
        try files.createSymbolicLink(at: link, withDestinationURL: root)
        #expect(throws: ProjectError.unsafeFile) { try OrbitExample.install(in: root, catalog: orbit073) }
        #expect(try files.contentsOfDirectory(atPath: root.path) == ["BundledOrbit"])
    }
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
        let current = try OrbitExample.install(in: root, catalog: orbit073)
        let game = try #require(current.url)
        let vendored = game.appendingPathComponent("Shaker/Package.swift")
        try FileManager.default.createDirectory(at: vendored.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("// new dependency".utf8).write(to: vendored)
        #expect(try OrbitExample.install(in: root) { throw ProjectError.missing } == current)
        #expect(try OrbitExample.restore(in: root) { throw ProjectError.missing } == current)
        #expect(try OrbitExample.previous(in: root) == nil)
    }
}
