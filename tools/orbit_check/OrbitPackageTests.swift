import Foundation
import ShakerWorkspace
import Testing

@Test func existingExamplesOnlyAdvertiseTheProductsTheyShip() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let catalog = try #require(try ExampleLibrary.install(in: root) { StarterPackage.files })
    let folder = try #require(try SwiftPackageFolder(opening: catalog))
    let manifest = try #require(folder.summary)
    #expect(manifest.executables == ["ReadingRoom", "Slalom"])
    #expect(OrbitExample.usesBundledShaker(manifest))
    #expect(manifest.dependencies.first?.matches(url: OrbitExample.shakerURL, exact: OrbitExample.shakerVersion) == true)
    #expect(manifest.targets.keys.sorted() == ["ReadingRoom", "ReadingRoomTests", "Slalom", "SlalomGameTests"])
    let slalom = ["Course.swift", "SlalomApp.swift", "SlalomScene.swift"].map { "Sources/Slalom/" + $0 }
    let room = ["ReadingRoomApp.swift", "ReadingRoomCommandLine.swift", "ReadingRoomView.swift", "Scene.swift"]
        .map { "Sources/ReadingRoom/" + $0 }
    let tests = ["Tests/SlalomGameTests/SlalomTests.swift", "Tests/ReadingRoomTests/RoomPreviewTests.swift"]
    #expect(folder.paths(forProduct: "Slalom") == ["Package.swift"] + slalom)
    #expect(folder.paths(forProduct: "ReadingRoom") == ["Package.swift"] + room)
    #expect(Set(folder.paths) == Set(["Package.swift"] + slalom + room + tests))
    #expect(Set(StarterPackage.files.keys) == Set(folder.paths))
}

private func orbitRunfiles() throws -> URL {
    let env = ProcessInfo.processInfo.environment
    let runfiles = try #require(env["TEST_SRCDIR"])
    let workspace = try #require(env["TEST_WORKSPACE"])
    return URL(fileURLWithPath: runfiles).appendingPathComponent(workspace)
}

/// Exercise the resource that goes in Shaker.app with the editor's real
/// package reader, including the path expected by the live Gravity editor.
@Test func orbitAndItsWebDownloadUseTheSameGameAndPinnedFramework() throws {
    let sources = try orbitRunfiles()
    let catalog = sources.appendingPathComponent("Examples/Orbit/OrbitProject.json")
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }

    let data = try Data(contentsOf: catalog)
    let installed = try OrbitExample.install(in: root) { data }
    let folder = try #require(installed.url)
    let game = try #require(try SwiftPackageFolder(opening: folder))
    let manifest = try #require(game.summary)
    #expect(manifest.name == "Orbit")
    #expect(OrbitExample.usesBundledShaker(manifest))
    #expect(manifest.dependencies.first?.matches(url: OrbitExample.shakerURL, exact: OrbitExample.shakerVersion) == true)
    #expect(manifest.executableTargets == ["Orbit": "Orbit"])
    let product = try #require(game.paths(forProduct: "Orbit"))
    #expect(product.contains("Orbit/OrbitApp.swift"))
    #expect(product.contains("Orbit/OrbitCommandLine.swift"))
    #expect(product.contains("Orbit/Abilities/Gravity.swift"))
    #expect(product.allSatisfy { $0 == "Package.swift" || $0.hasPrefix("Orbit/") })
    let text = String(decoding: try game.open("Package.swift").original, as: UTF8.self)
    #expect(!text.contains(".package(path:"))
    #expect(manifest.targets["Orbit"]?.productsByPackage["shaker"]?.sorted()
            == ["ShakerGeometry", "ShakerScene", "ShakerWorld"])
    #expect(!files.fileExists(atPath: folder.appendingPathComponent("Shaker").path))

    // Start from the genrule's declared input runfiles. Iterating only the
    // installed paths would miss a source omitted by the catalog generator.
    let base = sources.appendingPathComponent("Examples/Orbit", isDirectory: true)
    let app = try files.subpathsOfDirectory(atPath: base.path)
        .filter { $0.hasSuffix(".swift") }
        .map { "Orbit/" + $0 }
    let swift = Set(app + ["Package.swift"])
    let notices: Set<String> = ["LICENSE", "OrbitCredits.txt"]
    let bundled = try JSONDecoder().decode([String: String].self, from: data)
    #expect(swift.union(notices).symmetricDifference(bundled.keys).isEmpty)
    #expect(swift.symmetricDifference(game.paths).isEmpty)
    #expect(swift.symmetricDifference(product).isEmpty)

    // The browser uses the same catalog for its source list and ZIP, with
    // the name of the enclosing package matching the extracted directory.
    let web = try Data(contentsOf: base.appendingPathComponent("OrbitSource.json"))
    let browser = try JSONDecoder().decode([String: String].self, from: web)
    #expect(Set(browser.keys) == Set(bundled.keys))
    for path in bundled.keys where path != "Package.swift" {
        #expect(browser[path] == bundled[path])
    }
    let download = try OrbitExample.saveFreshCopy(
        to: root.resolvingSymlinksInPath().appendingPathComponent("Examples")) { web }
    let package = try #require(try SwiftPackageFolder(opening: download))
    let summary = try #require(package.summary)
    #expect(summary.name == "Examples")
    #expect(OrbitExample.usesBundledShaker(summary))
    #expect(summary.dependencies.first?.matches(url: OrbitExample.shakerURL, exact: OrbitExample.shakerVersion) == true)
    #expect(summary.targets == manifest.targets)
    #expect(summary.products == manifest.products)
    #expect(package.paths(forProduct: "Orbit") == product)

    let choice = root.resolvingSymlinksInPath().appendingPathComponent("Fresh Orbit", isDirectory: true)
    let copy = try OrbitExample.saveFreshCopy(to: choice) { data }
    let exported = try #require(try SwiftPackageFolder(opening: copy, includingResources: true))
    #expect(swift.symmetricDifference(exported.paths).isEmpty)
    #expect(exported.inventory?.resourcePaths == notices)
    for (path, source) in bundled {
        #expect(try Data(contentsOf: copy.appendingPathComponent(path)) == Data(source.utf8))
    }

    for path in app {
        let original = try Data(contentsOf: sources.appendingPathComponent("Examples/" + path))
        #expect(try game.open(path).original == original)
    }
    for notice in notices {
        let source = notice == "LICENSE" ? notice : "Examples/Orbit/" + notice
        let original = try Data(contentsOf: sources.appendingPathComponent(source))
        #expect(try Data(contentsOf: folder.appendingPathComponent(notice)) == original)
    }
}

@Test func bundledOrbitOpensOfflineAndKeepsTheUsersOnlyCopyOnUpgrade() throws {
    let catalog = try orbitRunfiles().appendingPathComponent("Examples/Orbit/OrbitProject.json")
    let original = try Data(contentsOf: catalog)
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? files.removeItem(at: root) }

    // An unrelated project with the same name must never become the example.
    let other = root.appendingPathComponent("Orbit", isDirectory: true)
    try files.createDirectory(at: other, withIntermediateDirectories: true)
    let otherFile = other.appendingPathComponent("Package.swift")
    let otherBytes = Data("// my own project".utf8)
    try otherBytes.write(to: otherFile)

    let installed = try OrbitExample.install(in: root) { original }
    let url = try #require(installed.url)
    let package = try #require(try SwiftPackageFolder(opening: url))
    let path = try #require(package.openingSource(for: "Orbit"))
    #expect(path == "Orbit/Abilities/Gravity.swift")
    var gravity = try package.open(path)
    // Run can identify and read the whole game without a checkout or a
    // Package.resolved. The host uses the linked renderer for this product.
    let run = try ProjectProgram(package: package, product: "Orbit", file: gravity)
    #expect(run.example == .orbit)
    #expect(run.sources[path] == gravity.original)
    #expect(!files.fileExists(atPath: url.appendingPathComponent(".build").path))
    #expect(!files.fileExists(atPath: url.appendingPathComponent("Package.resolved").path))
    let saved = gravity.original + Data("\n// my extra boost\n".utf8)
    gravity.draft = saved
    try gravity.save()

    // A replacement bundle is unavailable on this launch. Reading the
    // installed project, hiding it and restoring it must all work anyway.
    func unavailable() throws -> Data { throw ProjectError.missing }
    #expect(try OrbitExample.install(in: root, catalog: unavailable) == installed)
    #expect(try OrbitExample.setRemoved(true, in: root) == .removed)
    #expect(try OrbitExample.install(in: root) { original } == .removed)
    #expect(try OrbitExample.restore(in: root, catalog: unavailable) == installed)
    #expect(try OrbitExample.previous(in: root) == nil)
    let reopened = try #require(try SwiftPackageFolder(opening: url))
    let next = try ProjectProgram(package: reopened, product: "Orbit", file: reopened.open(path))
    #expect(next.example == .orbit)
    #expect(next.sources[path] == saved)
    #expect(try Data(contentsOf: otherFile) == otherBytes)
    #expect(try Data(contentsOf: catalog) == original)
    #expect(try files.contentsOfDirectory(atPath: root.path).sorted() == ["BundledOrbit", "Orbit"])
}
