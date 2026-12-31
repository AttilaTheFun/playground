import Foundation
import ShakerWorkspace
import Testing

private func exportJob(_ folder: SwiftPackageFolder, _ product: String) -> ProjectExportJob {
    ProjectExportJob(package: folder, project: nil, product: product,
                     hasUnsavedChanges: false, runID: "test", source: "")
}

private func androidID(_ job: ProjectExportJob) throws -> String {
    let project = try job.androidProject(site: ["index.html": Data("Hello".utf8)])
    let labels = try #require(project["app/src/main/res/values/strings.xml"])
    #expect(String(decoding: labels, as: UTF8.self).contains("\"\(job.name)\""))
    let settings = try #require(project["app/build.gradle"])
    let config = String(decoding: settings, as: UTF8.self)
    let line = try #require(config.range(of: #"applicationId 'org\.example\.shaker\.app[a-z0-9]+'"#, options: .regularExpression))
    return String(try #require(config[line].split(separator: "'").last))
}

@Test func exportedAppsUseTheSelectedProductForTheirFilesAndIdentity() throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try ExampleLibrary.create([
        "Package.swift": """
        import PackageDescription
        let package = Package(name: "Suite", products: [
            .executable(name: "Red", targets: ["First"]),
            .executable(name: "Blue", targets: ["Second"]),
            .library(name: "Helpers", targets: ["Shared"])
        ], targets: [
            .executableTarget(name: "First"), .executableTarget(name: "Second"), .target(name: "Shared")
        ])
        """,
        "Sources/First/App.swift": "import SwiftUI\n@main struct First: App { var body: some Scene { WindowGroup { Text(label) } } }",
        "Sources/First/Label.swift": "let label = \"First app\"",
        "Sources/Second/App.swift": "import SwiftUI\n@main struct Second: App { var body: some Scene { WindowGroup { Text(label) } } }",
        "Sources/Second/Label.swift": "let label = \"Second app\"",
        "Sources/Shared/Library.swift": "public struct Helper {}"
    ], at: root)
    let folder = try #require(try SwiftPackageFolder(opening: directory))
    var identities = Set<String>()
    for (name, target) in [("Blue", "Second"), ("Red", "First")] {
        let job = exportJob(folder, name)
        let program = try ProjectExportInput.savedProduct(package: folder, project: nil, product: name,
                                                           hasUnsavedChanges: false, source: "")
        #expect(job.appFiles == ["Sources/\(target)/App.swift", "Sources/\(target)/Label.swift"])
        #expect(program.sources.keys.sorted() == job.appFiles)
        #expect(job.name == name)
        #expect(job.packageName == "Suite")
        identities.insert(try androidID(job))
    }
    #expect(identities.count == 2)
    for choice in ["", "Helpers", "First", "Unknown"] {
        let job = exportJob(folder, choice)
        #expect(job.appFiles.isEmpty && !job.kinds.contains(.ipa) && !job.kinds.contains(.dmg))
        #expect(throws: ProjectExportError.self) {
            try ProjectExportInput.savedProduct(package: folder, project: nil, product: choice,
                                                hasUnsavedChanges: false, source: "")
        }
    }
}

@Test func appIdentitySurvivesLossyLabelsAndSingleAppExportsKeepTheirIDs() throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = "import SwiftUI\n@main struct Demo: App { var body: some Scene { WindowGroup { Text(\"OK\") } } }"
    func suite(_ products: [String]) throws -> SwiftPackageFolder {
        let entries = products.map { ".executable(name: \"\($0)\", targets: [\"Demo\"])," }
        let directory = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "My Suite", products: [
                \(entries.joined(separator: "\n"))
                .library(name: "Shared", targets: ["Shared"])
            ], targets: [.executableTarget(name: "Demo"), .target(name: "Shared")])
            """,
            "Sources/Demo/App.swift": source,
            "Sources/Shared/Library.swift": "public struct Helper {}"
        ], at: root.appendingPathComponent(UUID().uuidString))
        return try #require(try SwiftPackageFolder(opening: directory))
    }

    let prefix = String(repeating: "X", count: 50)
    let products = ["Blue-App", "BlueApp", "Blue_App", "blueapp", prefix + "A", prefix + "B"]
    let folder = try suite(products)
    let original = try suite(["Blue-App", "BlueApp"])
    var labels = Set<String>(), ids = Set<String>()
    for product in products {
        let job = exportJob(folder, product)
        #expect(job.appFiles == ["Sources/Demo/App.swift"])
        #expect(job.name.count <= 42)
        labels.insert(job.name.lowercased())
        let id = try androidID(job)
        ids.insert(id)
        let project = try job.appleProject(source: source, platform: "ios")
        let settings = try #require(project["App.xcodeproj/project.pbxproj"])
        #expect(String(decoding: settings, as: UTF8.self).contains("PRODUCT_BUNDLE_IDENTIFIER = \(id);"))
    }
    #expect(ids.count == products.count && labels.count == products.count)
    let previousID = try androidID(exportJob(original, "Blue-App"))
    #expect(try androidID(exportJob(folder, "Blue-App")) == previousID)

    let single = try suite(["Blue-App"])
    for choice in ["Blue-App", ""] {
        let job = exportJob(single, choice)
        #expect(job.name == "My Suite" && job.packageName == "My Suite")
        #expect(try androidID(job) == "org.example.shaker.appmysuite")
    }
    let library = exportJob(single, "Shared")
    #expect(library.appFiles.isEmpty && !library.kinds.contains(.iosProject))
    #expect(throws: ProjectExportError.self) {
        try ProjectExportInput(package: single, project: nil, product: "Shared", hasUnsavedChanges: false, source: "")
    }
}

@Test func exportDiscoversHelpersAddedAfterNewProjectAndRejectsLaterChanges() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let directory = try StarterApp.create(named: "My App", in: root)
    let main = directory.appendingPathComponent(StarterApp.appEntry)
    let source = try String(contentsOf: main, encoding: .utf8)
        .replacingOccurrences(of: #"Text("Hello, world!")"#, with: "Greeting()")
    #expect(source.contains("Greeting()"))
    try Data(source.utf8).write(to: main)
    let opened = try #require(try SwiftPackageFolder(opening: directory, includingResources: true))
    let entry = try opened.open(StarterApp.appEntry)
    #expect(exportJob(opened, "MyApp").kinds.contains(.macProject))

    let view = "Sources/MyApp/Views/Greeting.swift", model = "Sources/MyApp/Model/Caption.swift"
    for (path, text) in [
        view: """
        import SwiftUI
        struct Greeting: View { var body: some View { Text(caption) } }
        #Preview("Studio") { Text("Preview only") }
        """,
        model: #"let caption = "From the helper""#
    ] {
        let file = directory.appendingPathComponent(path)
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
    #expect(throws: ProjectExportError.self) {
        try ProjectExportInput(package: opened, project: entry, product: "MyApp", hasUnsavedChanges: false, source: source)
    }
    let scan = try opened.refreshed()
    var editing = opened
    var manifest = try editing.open("Package.swift")
    manifest.draft.append(32)
    try editing.storeDraft(manifest, at: "Package.swift")
    let parked = try editing.adoptingIndex(of: scan)
    #expect(parked.hasDraft("Package.swift"))
    #expect(exportJob(parked, "MyApp").appFiles.isEmpty)

    let current = try opened.adoptingIndex(of: scan)
    let job = exportJob(current, "MyApp")
    #expect(job.appFiles == [StarterApp.appEntry, view, model].sorted())
    #expect(job.kinds.contains(.website) && job.kinds.contains(.ipa) && job.kinds.contains(.dmg))
    #expect(!job.kinds.contains(.macProject) && !job.kinds.contains(.iosProject))
    func capture() throws -> ProjectProgram {
        try ProjectExportInput.savedProduct(package: current, project: entry, product: job.product,
                                            hasUnsavedChanges: false, source: source)
    }
    let saved = try capture()
    let inputs = try ProjectExportInput.appleApplications(saved)
    try ProjectExportInput.validateDirectBuild(inputs)
    #expect(inputs.contains { $0.contains("From the helper") })
    #expect(!inputs.contains { $0.contains("Preview only") })
    try Data().write(to: directory.appendingPathComponent("Sources/MyApp/Later.swift"))
    #expect(throws: ProjectProgram.Issue.changed) { try capture() }
    #expect(throws: ProjectProgram.Issue.changed) { try saved.validate() }
}

@Test func anUnrelatedOrbitKeepsItsOwnExportChoices() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    // Even with the bundled dependency and a matching helper path, this
    // is an ordinary executable. Its model should still be available.
    let directory = try ExampleLibrary.create([
        "Package.swift": """
        import PackageDescription
        let package = Package(name: "Orbit", dependencies: [
            .package(url: "\(OrbitExample.shakerURL)", exact: "\(OrbitExample.shakerVersion)")
        ], targets: [.executableTarget(name: "Orbit", path: "Orbit")])
        """,
        "Orbit/OrbitApp.swift": "@main struct OrbitApp { static func main() {} }",
        "Orbit/Abilities/Gravity.swift": "let gravity = 9.8"
    ], at: root)
    try Data("solid Moon\nendsolid Moon\n".utf8).write(to: directory.appendingPathComponent("Moon.stl"))
    let folder = try #require(try SwiftPackageFolder(opening: directory, includingResources: true))
    #expect(folder.openingSource(for: "Orbit") == "Orbit/OrbitApp.swift")
    let gravity = "Orbit/Abilities/Gravity.swift"
    #expect(folder.openingSource(for: "Orbit", restoring: gravity) == gravity)
    for product in ["Orbit", ""] {
        let job = exportJob(folder, product)
        #expect(job.appFiles.count == 2)
        #expect(!job.kinds.contains(.soundtrack))
        #expect(job.models == [.asset("Moon.stl")])
    }
}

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
    #expect(ProjectExportInput.appFiles(package: folder, project: nil, product: "ReadingRoom", hasUnsavedChanges: false).isEmpty)
    #expect(ProjectExportInput.appFiles(package: folder, project: nil, product: "", hasUnsavedChanges: false).isEmpty)
    let course = catalog.appendingPathComponent("Sources/Slalom/Course.swift")
    let original = try String(contentsOf: course, encoding: .utf8)
    let changed = original.replacingOccurrences(of: "return 92", with: "return 116")
    #expect(changed != original)
    try Data(changed.utf8).write(to: course, options: .atomic)
    let program = try ProjectExportInput.savedProduct(package: folder, project: folder.open("Sources/Slalom/Course.swift"),
                                                      product: "Slalom", hasUnsavedChanges: false, source: changed)
    #expect(program.sources.keys.sorted() == slalom)
    #expect(program.sources["Sources/Slalom/Course.swift"] == Data(changed.utf8))
    try ProjectExportInput.validateDirectBuild(ProjectExportInput.appleApplications(program))
    try program.validate()
}

@Test func untouchedSlalom073UsesNativePlayWithoutChangingSavedOrExportedBytes() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let app = "Sources/Slalom/SlalomApp.swift"
    let course = "Sources/Slalom/Course.swift"
    var previous = StarterPackage.files
    let manifest = try #require(previous["Package.swift"])
    previous["Package.swift"] = manifest.replacingOccurrences(of: OrbitExample.shakerVersion, with: "0.73.1")
    let current = try #require(previous[app])
    #expect(!current.contains("import SlalomGame"))
    let old = current.replacingOccurrences(of: "import SwiftUI\n", with: """
    #if !SWIFT_PACKAGE && canImport(SlalomGame)
    import SlalomGame
    #endif
    import SwiftUI

    """)
    #expect(old != current)
    previous[app] = old
    let installed = try #require(try ExampleLibrary.install(in: root) { previous })
    #expect(try ExampleLibrary.install(in: root) { StarterPackage.files } == installed)
    let folder = try #require(try SwiftPackageFolder(opening: installed))
    let appURL = installed.appendingPathComponent(app)
    func stage() throws -> ProjectProgram {
        let program = try ProjectProgram(package: folder, product: "Slalom", file: nil)
        #expect(program.example == .slalom)
        return program
    }
    let stock = try stage()
    #expect(stock.exampleEdits(comparedTo: StarterPackage.files, liveGravity: false) == nil)
    #expect(stock.sources[app] == Data(old.utf8))
    #expect(throws: ProjectExportError.self) {
        try ProjectExportInput.validateDirectBuild(ProjectExportInput.appleApplications(stock))
    }
    #expect(try Data(contentsOf: appURL) == Data(old.utf8))

    let edited = old + " "
    let draft = stock.exampleEdits(comparedTo: StarterPackage.files, liveGravity: false, draft: (app, edited))
    #expect(draft?.paths == [app] && draft?.canBuild == true)
    for change in [edited, old.replacingOccurrences(of: "import SlalomGame", with: "import Other")] {
        try Data(change.utf8).write(to: appURL)
        let program = try stage()
        #expect(program.exampleEdits(comparedTo: StarterPackage.files, liveGravity: false)?.paths == [app])
        #expect(program.exampleEdits(comparedTo: StarterPackage.files, liveGravity: false, draft: (app, old)) == nil)
    }
    try Data(old.utf8).write(to: appURL)
    try Data("// my gates".utf8).write(to: installed.appendingPathComponent(course))
    let changed = try stage().exampleEdits(comparedTo: StarterPackage.files, liveGravity: false)
    #expect(changed?.paths == [course] && changed?.canBuild == true)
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
    #expect(game.openingSource(for: "Orbit") == "Orbit/Abilities/Gravity.swift")
    let job = exportJob(game, "Orbit")
    #expect(job.models == [.courier])
    #expect(job.kinds.contains(.soundtrack))
    #expect(job.appFiles.isEmpty)
    #expect(job.kinds.contains(.website) && job.kinds.contains(.apk) && job.kinds.contains(.android))
    #expect(!job.kinds.contains(.dmg) && !job.kinds.contains(.ipa))
    #expect(exportJob(game, "").orbit)
    #expect(!exportJob(game, "Other").orbit)
    let product = try #require(game.paths(forProduct: "Orbit"))
    #expect(product.contains("Orbit/OrbitApp.swift"))
    #expect(product.contains("Orbit/OrbitCommandLine.swift"))
    #expect(product.contains("Orbit/Abilities/Gravity.swift"))
    #expect(product.allSatisfy { $0 == "Package.swift" || $0.hasPrefix("Orbit/") })
    let entry = try game.open("Package.swift")
    let text = String(decoding: entry.original, as: UTF8.self)
    let editingManifest = ProjectExportJob(package: game, project: entry, product: "Orbit", hasUnsavedChanges: true,
                                           runID: "test", source: text + "\n// changing dependencies")
    #expect(!editingManifest.orbit)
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
    #expect(exportJob(package, "Orbit").orbit)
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
