import Foundation
import ShakerMedia
import Testing

@MainActor
@Test func installedPackageSurvivesEditsRelaunchAndExplicitRemoval() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = AndroidSources(root: root)
    let zip = try Data(contentsOf: URL(fileURLWithPath: "shared/app/Examples.zip"))
    let first = try await storage.examples(reusing: nil, restoring: false) { zip }
    let folder = try #require(first)
    try folder.register(named: "Examples")
    let path = "Sources/Game2048/Game2048.swift"
    let slot = try #require(folder.paths.firstIndex(of: path))
    let opened = await folder.select(slot)
    #expect(opened)
    #expect(folder.package?.products.count == 11)
    folder.chooseProduct("2048")
    let before = try #require(folder.text)
    let after = before + "\n// My change\n"
    let sources = storage.sources
    let build = try await BrowserProgram(.product("2048"), in: folder)
    #expect(build.targetFiles.contains(path))
    try await build.validate(in: folder)
    let saved = try await sources.replace(folder.id, slot, before, after)
    #expect(saved)
    let revision = BrowserRevision(count: folder.paths.count, expected: [slot: before])
    let stale = try await sources.replaceChecked(folder.id, slot, revision, before)
    #expect(!stale)
    await #expect(throws: BrowserProgram.Issue.self) { try await build.validate(in: folder) }
    let reopened = try await storage.examples(reusing: nil, restoring: false) {
        Issue.record("Reinstalled an edited package")
        return zip
    }
    let second = try #require(reopened)
    #expect(second.id == folder.id)
    let selected = await second.select(slot)
    #expect(selected)
    #expect(second.text == after)
    let exported = try await BrowserPackage.archive(second)
    var files = try ProjectArchive.files(in: zip)
    files[path] = Data(after.utf8)
    #expect(try ProjectArchive.files(in: exported) == files)
    try await second.removeSources()
    try FileManager.default.removeItem(at: root.appendingPathComponent(second.id))
    let removed = try await storage.examples(reusing: nil, restoring: false) { zip }
    #expect(removed == nil)
    let restored = try await storage.examples(reusing: nil, restoring: true) { zip }
    #expect(restored != nil && restored?.id != second.id)
}

@MainActor
@Test func newPackageUsesTheSameSourceStore() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let sources = AndroidSources(root: root).sources
    let folder = try await BrowserFolder.create(named: "Lantern", template: .toolkit, in: root, sources: sources)
    try folder.register(named: "Lantern")
    let restored = try #require(BrowserFolder.registered(in: root, sources: sources).first?.folder)
    let opened = await restored.select(restored.selected)
    #expect(opened)
    #expect(restored.path == "Sources/MyApp/App.swift")
    #expect(restored.text?.contains("Text(Greeting.message)") == true)
    #expect(restored.product == "MyApp")
    let files = try ProjectTemplate.toolkit.files(named: "Lantern")
    #expect(try ProjectArchive.files(in: await BrowserPackage.archive(restored)) == files)
    #expect(restored.chooseProduct("MyCLI"))
    let command = try await BrowserProgram(.product("MyCLI"), in: restored)
    #expect(command.commandMain != nil)
    let graph = try JSONDecoder().decode(BrowserProgram.Snapshot.self, from: Data(command.source.utf8))
    #expect(graph.modules.map(\.name) == ["ProjectLibrary", "MyCLI"])
    let message = try #require(graph.modules.first?.resources.first)
    #expect(message.path == "ProjectLibrary/Message.txt")
    #expect(Data(base64Encoded: message.data) == files["Resources/ProjectLibrary/Message.txt"])
    #expect(restored.chooseProduct("ProjectLibrary"))
    let library = try await BrowserProgram(.product("ProjectLibrary"), in: restored)
    #expect(library.libraryModule == "ProjectLibrary")
    #expect(library.commandMain == nil)
    await #expect(throws: BrowserSelection.Failure.self) { try await sources.read("../outside", 0) }
}

@MainActor
@Test func importedAssetsRemainAvailableAfterUndoAndRelaunch() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let sources = AndroidSources(root: root).sources
    let manifest = """
    import PackageDescription
    let package = Package(name: "Print", products: [.library(name: "Poster", targets: ["Poster"])],
        targets: [.target(name: "Poster", resources: [.copy("Resources")])])
    """
    let picture = "Sources/Poster/Resources/Tile.bmp"
    let original = try ImageInput.gradient(width: 12, height: 24, first: 0, last: 0xABCD).render([]).bmp()
    let recipe = MediaDocument.image(ImageRecipe(source: .resource(picture)))
    let source = "Sources/Poster/Print.swift"
    let zip = try ProjectExport.zip([
        "Package.swift": Data(manifest.utf8), source: Data(try recipe.swiftSource().utf8), picture: original
    ])
    let folder = try await BrowserPackage(zip).copy(in: root, sources: sources)
    try folder.register(named: "Print")
    let slot = try #require(folder.paths.firstIndex(of: source))
    let opened = await folder.select(slot, waitForIndex: true)
    #expect(opened)
    let entry = try #require(folder.content?.entries.first)
    await folder.inspect(entry)
    let image = try #require(folder.media)
    let imported = try ImageInput.gradient(width: 180, height: 190, first: 0xABCDEF, last: 0x123456).render([]).bmp()
    #expect(imported.count > 65_536)
    await folder.saveMedia(.importSource(imported), original: image)
    let edited = try #require(folder.media)
    let path = try #require(edited.resourcePaths.first)
    #expect(path.hasPrefix("Sources/Poster/Resources/Import-"))
    await folder.undoContent()
    #expect(folder.media == image)
    await folder.undoContent()
    #expect(folder.media == edited)
    await folder.saveMedia(.freeze, original: edited)
    let frozen = try #require(folder.media)
    #expect(frozen.resourcePaths.count == 2)
    let restored = try #require(BrowserFolder.registered(in: root, sources: sources).first?.folder)
    let selected = await restored.select(slot, waitForIndex: true)
    #expect(selected)
    await restored.inspect(entry)
    #expect(restored.media == frozen)
    await restored.saveMedia(.flatten, original: frozen)
    let flat = try #require(restored.media)
    #expect(flat.resourcePaths.count == 1)
    #expect(restored.paths.count == 6)
    await folder.saveMedia(.flatten, original: frozen)
    #expect(folder.contentError != nil)
    let files = try ProjectArchive.files(in: await BrowserPackage.archive(restored))
    #expect(files[picture] == original)
    #expect(files[path] == imported)
    for path in frozen.resourcePaths + flat.resourcePaths { #expect(files[path] == imported) }
}

@MainActor
@Test func creationAppendsAnOrdinaryTargetMemberAndKeepsItsSelection() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let sources = AndroidSources(root: root).sources
    let manifest = """
    import PackageDescription
    let package = Package(name: "Sample", dependencies: [.package(path: "../Shaker")], targets: [
        .target(name: "Art", dependencies: [
            .product(name: "ShakerEditor", package: "Shaker"),
            .product(name: "ShakerMedia", package: "Shaker")
        ], sources: ["Paper"], resources: [.process("Resources")])
    ])
    """
    let rootSource = "Sources/Art/Paper/Existing.swift"
    let resource = "Sources/Art/Resources/Winter.bmp"
    let original = try ImageInput.gradient(width: 10, height: 16, first: 0, last: 0xABCDEF).render([]).bmp()
    let files = [
        "Package.swift": Data(manifest.utf8), rootSource: Data("struct Existing {}".utf8), resource: original,
        "Editor.swift": Data("import ShakerEditorDescription\nlet editors = EditorConfiguration(editors: [.image], navigator: .content)".utf8)
    ]
    let zip = try ProjectExport.zip(files)
    let folder = try await BrowserPackage(zip).copy(in: root, sources: sources)
    try folder.register(named: "Sample")
    let slot = try #require(folder.paths.firstIndex(of: rootSource))
    await folder.select(slot, waitForIndex: true)
    #expect(folder.contentError == nil)
    #expect(folder.package != nil)
    let location = try #require(folder.mediaLocations.first)
    let choices = try folder.mediaOptions(at: location)
    #expect(choices == [.gradient, .resource(resource)])
    #expect(throws: ProjectMediaOptions.Issue.duplicate) {
        try folder.mediaPath(named: "existing", at: location)
    }
    #expect(throws: ProjectMediaOptions.Issue.name) {
        try folder.mediaPath(named: "../escape.swift", at: location)
    }
    let old = try #require(BrowserFolder.restore(id: folder.id, in: root, sources: sources))
    await old.select(slot, waitForIndex: true)
    let path = try await folder.createMedia(named: "Sky", source: .resource(resource), at: location)
    #expect(path == "Sources/Art/Paper/Sky.swift")
    await #expect(throws: EditableSource.Failure.self) {
        try await old.createMedia(named: "Sky", source: .gradient, at: location)
    }
    let index = try #require(folder.paths.firstIndex(of: path))
    await folder.select(index, waitForIndex: true)
    let restored = try #require(BrowserFolder.registered(in: root, sources: sources).first?.folder)
    await restored.select(restored.selected, waitForIndex: true)
    #expect(restored.path == path)
    let entry = try #require(restored.content?.entries(in: path).first)
    await restored.inspect(entry)
    #expect(restored.media?.resourcePath == resource)
    let exported = try ProjectArchive.files(in: await BrowserPackage.archive(old))
    #expect(exported.count == files.count + 1)
    for (name, data) in files { #expect(exported[name] == data) }
    #expect(exported[path] == Data(try MediaDocument.image(ImageRecipe(source: .resource(resource))).swiftSource().utf8))
}

@MainActor
@Test func deckPicturesSurviveUndoAndReopeningTheProject() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let sources = AndroidSources(root: root).sources
    let folder = try await BrowserFolder.create(named: "Talk", template: .deck, in: root, sources: sources)
    try folder.register(named: "Talk")
    #expect(await folder.select(folder.selected, waitForIndex: true))
    let entry = try #require(folder.content?.entries.first { $0.media == .deck })
    await folder.inspect(entry)
    let a = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAF0lEQVR4nAXBAQEAAACCIJ433UAkQ8EBOtIFezr++0YAAAAASUVORK5CYII="))
    let b = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEUlEQVR4nGP4z8DA8J8BSgAAGfQC/vIq8iEAAAAASUVORK5CYII="))
    let deck = try Deck(slides: [Slide(elements: [Deck().picture(a), Deck().picture(b), Deck().picture(a)])])
    await folder.editMedia(.deck(deck), original: .deck(.starter))
    let edited = try #require(folder.media)
    try #require(edited.resourcePaths.count == 2)
    await folder.undoContent()
    #expect(folder.media == .deck(.starter))
    await folder.undoContent()
    let reopened = try #require(BrowserFolder.restore(id: folder.id, in: root, sources: sources))
    #expect(await reopened.select(reopened.selected, waitForIndex: true))
    await reopened.inspect(entry)
    #expect(reopened.media == edited)
    let files = try ProjectArchive.files(in: await BrowserPackage.archive(reopened))
    #expect(files[edited.resourcePaths[0]] == a)
    #expect(files[edited.resourcePaths[1]] == b)
}
