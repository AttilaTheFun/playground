import Foundation
import ShakerWorkspace
import Testing

/// Use exactly the archive shipped by the app. Exercise source selection
/// and staging without evaluating any manifest or downloading dependencies.
@Test func installedExamplesOpenIndependentlyAndRespectRemoval() throws {
    let manager = FileManager.default
    let home = manager.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: home) }
    let prior = home.appendingPathComponent("BundledProjects/Examples/Slalom/Main.swift")
    try manager.createDirectory(at: prior.deletingLastPathComponent(), withIntermediateDirectories: true)
    let personal = Data("// My own course\n".utf8)
    try personal.write(to: prior)
    let archive = try Data(contentsOf: URL(fileURLWithPath: "shared/app/Examples.zip"))
    let files = try ProjectBundle.files(in: archive)
    let installed = try #require(try ProjectBundle.installOnce(in: home) { archive })
    let folder = try #require(try SwiftPackageFolder(opening: installed, includingResources: true))
    let summary = try #require(folder.summary)
    let products = ["LivingRoom", "PocketWatch", "FallingVase", "Slalom", "2048", "Pokedex",
                    "HackerNews", "MapExplorer", "MemeCreator", "DatePlanner", "LivingTypography"]
    #expect(summary.products.map(\.name) == products.sorted())
    #expect(summary.preferredProduct("") == "2048")
    for product in products {
        let target = try #require(summary.executableTargets[product])
        let opening = try #require(folder.openingSource(for: product))
        #expect(summary.sourceTarget(containing: opening) == target)
        let file = try folder.open(opening)
        let program = try ProjectProgram(package: folder, product: product, file: file)
        #expect(try program.output() == .application)
        let members = Set(summary.sourcePaths(for: product, in: folder.paths))
        #expect(Set(program.sources.keys) == members)
        for path in members {
            #expect(program.sources[path] == files[path])
        }
        #expect(opening == "Sources/\(target)/App.swift")
        let preview = try ProjectProgram(package: folder, previewing: opening, file: file)
        #expect(try preview.previewSources(index: 0).keys.contains(opening))
        #if os(macOS) || os(Linux)
        let native = try NativeProductPlan(package: folder, product: product)
        #expect(!native.buildOnly)
        #expect(native.files.filter { $0.key != "Package.swift" } == program.sources)
        #endif
    }

    // An edit to any of the model's files invalidates its saved context.
    // Verify what a person actually sees after installation, including the
    // read-only parts. A stale JSON file by itself is not evidence of a pose.
    let content = try ProjectContent.read(folder)
    for (name, count) in [("Living Room", 95), ("Pocket Watch", 407)] {
        let item = try #require(content.gallery.first { $0.primary.name == name }?.primary)
        do {
            let document = try #require(try content.studioWithContext(item, in: folder))
            let context = try #require(document.companion, "Missing the saved pose for \(name)")
            #expect(context.instances.count == count)
        } catch {
            Issue.record("Could not load \(name) (\(error)). See tools/studio_context/README.md to regenerate the pose.")
        }
    }

    let course = installed.appendingPathComponent("Sources/Slalom/Course.swift")
    try personal.write(to: course)
    #expect(try ProjectBundle.installOnce(in: home) { throw ProjectError.missing } == installed)
    #expect(try Data(contentsOf: course) == personal)
    let moved = home.appendingPathComponent("User copy")
    try manager.moveItem(at: installed, to: moved)
    #expect(try ProjectBundle.installOnce(in: home) { throw ProjectError.missing } == nil)
    #expect(try ProjectBundle.installOnce(in: home, restoring: true) { archive } == installed)
    #expect(try Data(contentsOf: course) == files["Sources/Slalom/Course.swift"])
    #expect(try Data(contentsOf: moved.appendingPathComponent("Sources/Slalom/Course.swift")) == personal)
    #expect(try Data(contentsOf: prior) == personal)
}
