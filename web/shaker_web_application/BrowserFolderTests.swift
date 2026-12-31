import Foundation
import Testing

private let mainApp = """
import SwiftUI
@main struct TinyApp: App {
    var body: some Scene { WindowGroup { Text("Swift") } }
}
"""

@Test func savedStandaloneRunAndPreviewPreserveTheAuthoredProject() throws {
    let original = "import Isomer\n" + mainApp
    let id = UUID().uuidString
    let template = try BrowserSavedProgram(project: id, source: original, preview: nil)
    #expect(template.source.utf8.elementsEqual(original.utf8))
    #expect(template.project == id)
    let authored = original + """

    #Preview("First") { Text("One") }
    #Preview("Second") { Text("Two") }
    """
    let run = try BrowserSavedProgram(project: id, source: authored, preview: nil)
    let first = try BrowserSavedProgram(project: id, source: authored, preview: 0)
    let second = try BrowserSavedProgram(project: id, source: authored, preview: 1)
    #expect(Set([run.project, first.project, second.project]).count == 3)
    #expect(run.project == id && run.previewName == nil)
    #expect(run.source.contains("TinyApp") && !run.source.contains("#Preview"))
    #expect(first.previewName == "First" && !first.source.contains("TinyApp"))
    #expect(second.previewName == "Second")
    #expect(second.source.contains("Text(\"Two\")") && !second.source.contains("Text(\"One\")"))
    #expect(throws: BrowserProgram.Issue.self) {
        try BrowserSavedProgram(project: id, source: authored, preview: 2)
    }
    #expect(throws: BrowserProgram.Issue.self) {
        try BrowserSavedProgram(project: "folder-" + id, source: authored, preview: nil)
    }
}

@MainActor
private final class TestSources {
    var files: [String: [String]] = [:]

    var storage: BrowserSources {
        BrowserSources(
            create: { self.files[$0] = $1 },
            readMany: { folder, slots in
                await Task.yield()
                return try slots.map { slot in
                    guard let value = self.files[folder]?[slot] else { throw BrowserSelection.Failure.storage }
                    return value
                }
            },
            replace: { folder, slot, previous, text in
                await Task.yield()
                guard self.files[folder]?[slot].utf8.elementsEqual(previous.utf8) == true else { return false }
                self.files[folder]?[slot] = text
                return true
            },
            remove: { self.files[$0] = nil }
        )
    }
}

@MainActor
private func withFolder(_ test: (URL, BrowserSources) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    try await test(root, TestSources().storage)
}

@MainActor @Test func folderImportKeepsPathsAndRestoresTheSelectedLocalFile() async throws {
    try await withFolder { root, storage in
        let contents = ["// manifest", mainApp, "// helper", "// ignored", "// ignored", "// ignored"]
        let paths = ["Demo/Package.swift", "Demo/Sources/App/App.swift", "Demo/Tests/App.swift",
                     "Demo/.build/junk.swift", "Demo/DerivedData/Ignore.swift", "Demo/Notes.txt"]
        let selection = try BrowserSelection(paths.enumerated().map { i, path in
            BrowserSelection.Entry(path: path, size: contents[i].utf8.count)
        })
        #expect(selection.title == "Demo")
        var read: [Int] = []
        let folder = try await BrowserFolder.copy(selection, in: root, sources: storage) { index in
            read.append(index)
            return Data(contents[index].utf8)
        }
        #expect(Set(read) == [0, 1, 2])
        #expect(folder.items.map(\.name) == ["Package.swift", "Sources", "Tests"])
        let first = try #require(folder.items[1].children?.first?.children?.first)
        let second = try #require(folder.items[2].children?.first)
        #expect(first.name == second.name)
        #expect(first.id != second.id)
        #expect(folder.path == "Package.swift")
        let a = try #require(first.slot)
        let b = try #require(second.slot)
        #expect(await folder.select(a))
        #expect(try await BrowserProgram(.file, in: folder).source == "import Isomer\n" + mainApp)
        #expect(folder.text == mainApp)
        let changed = "import Isomer\n" + mainApp + "\n// first edit 🛰️"
        folder.edit(changed, slot: a)
        #expect(await folder.retry())
        #expect(try await BrowserProgram(.file, in: folder).source == changed)
        #expect(await folder.select(b))
        folder.edit("stale", slot: a)
        #expect(folder.text == "// helper")
        #expect(!folder.canRunFile)
        folder.edit("// test edit", slot: b)
        #expect(await folder.retry())
        let reopened = try #require(BrowserFolder.restore(id: folder.id, in: root, sources: storage))
        #expect(reopened.path == "Tests/App.swift")
        #expect(await reopened.select(reopened.selected))
        #expect(reopened.text == "// test edit")
        #expect(await reopened.select(a))
        #expect(reopened.text == changed)
        let other = try await BrowserFolder.copy(selection, in: root, sources: storage) { Data(contents[$0].utf8) }
        #expect(other.id != folder.id)
        #expect(await other.select(a))
        #expect(other.text == mainApp)
    }
}

@MainActor @Test func aManifestIsNeverARunnableFile() async throws {
    try await withFolder { root, storage in
        let paths = ["Demo/Package.swift", "Demo/Sibling/Package@swift-6.0.swift", "Demo/Sibling/Package.swift"]
        let selection = try BrowserSelection(paths.map { .init(path: $0, size: mainApp.utf8.count) })
        let folder = try await BrowserFolder.copy(selection, in: root, sources: storage) { _ in Data(mainApp.utf8) }
        for slot in selection.sources.indices {
            #expect(await folder.select(slot))
            #expect(folder.text == mainApp)
            #expect(!folder.canRunFile)
        }
    }
}

@MainActor @Test func explicitNewProjectOpensAnEditablePackageAndRemembersItsApp() async throws {
    try await withFolder { root, storage in
        for invalid in ["", "a\nb", "a/b", "a\\(run())", "a\"\u{301}()", String(repeating: "a", count: 256)] {
            await #expect(throws: BrowserSelection.Failure.invalidName) {
                _ = try await BrowserFolder.create(named: invalid, source: mainApp, in: root, sources: storage)
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        let template = "import Isomer\n" + mainApp
        let folder = try await BrowserFolder.create(named: "New café (2)", source: template, in: root, sources: storage)
        #expect(folder.paths == ["Package.swift", "Sources/MyApp/App.swift"])
        #expect(folder.path == "Sources/MyApp/App.swift")
        #expect(await folder.select(folder.selected))
        #expect(folder.product == "MyApp")
        #expect(folder.package?.name == "New café (2)")
        #expect(folder.package?.dependencies.isEmpty == true)
        #expect(try await BrowserProgram(.product("MyApp"), in: folder).source.utf8.elementsEqual(template.utf8))
        let edit = template + "\n#Preview { Text(\"Example\") }\n"
        folder.edit(edit, slot: folder.selected)
        #expect(await folder.retry())
        let reopened = try #require(BrowserFolder.restore(id: folder.id, in: root, sources: storage))
        #expect(await reopened.select(reopened.selected))
        #expect(reopened.text == edit)
        let run = try await BrowserProgram(.product("MyApp"), in: reopened)
        let preview = try await BrowserProgram(.preview(0), in: reopened)
        #expect(run.project != preview.project)
        #expect(!run.source.contains("#Preview"))
        #expect(preview.source.contains("Example"))
    }
}

@MainActor @Test func staleEditorKeepsItsDraftUntilExplicitReload() async throws {
    try await withFolder { root, storage in
        let selection = try BrowserSelection(["Demo/A.swift", "Demo/B.swift"].map { .init(path: $0, size: 0) })
        let a = try await BrowserFolder.copy(selection, in: root, sources: storage) { _ in Data() }
        let b = try #require(BrowserFolder.restore(id: a.id, in: root, sources: storage))
        #expect(await a.select(0))
        #expect(await b.select(0))
        for value in ["first", "second", "last"] { a.edit(value, slot: 0) }
        #expect(await a.select(1))
        #expect(try await storage.read(a.id, 0) == "last")
        b.edit("mine", slot: 0)
        #expect(await b.select(1) == false)
        #expect(b.selected == 0)
        #expect(b.text == "mine")
        #expect(b.conflict)
        b.edit("mine, continued", slot: 0)
        #expect(await b.retry() == false)
        #expect(await b.select(0) == false)
        #expect(try await storage.read(b.id, 0) == "last")
        #expect(b.text == "mine, continued")
        #expect(await b.select(0, discardDraft: true))
        #expect(!b.conflict)
        #expect(b.text == "last")
        b.edit("new", slot: 0)
        #expect(await b.retry())
        #expect(try await storage.read(a.id, 0) == "new")
        try await storage.remove(a.id)
        b.edit("draft after removal", slot: 0)
        #expect(await b.retry() == false)
        #expect(await b.select(0, discardDraft: true) == false)
        #expect(b.text == "draft after removal")
        #expect(b.conflict)
    }
}

@MainActor @Test func independentRegistrationsOnlyRestoreDeliberatelyKeptCopies() async throws {
    try await withFolder { root, storage in
        let first = try await BrowserFolder.create(named: "First", source: mainApp, in: root, sources: storage)
        let second = try await BrowserFolder.create(named: "Second", source: mainApp, in: root, sources: storage)
        #expect(BrowserFolder.registered(in: root, sources: storage).isEmpty)
        try first.register(named: "First")
        try second.register(named: "Second")
        let restored = BrowserFolder.registered(in: root, sources: storage)
        #expect(Set(restored.map(\.name)) == ["First", "Second"])
        let stale = try #require(restored.first(where: { $0.folder.id == first.id })?.folder)
        #expect(await stale.select(stale.selected))
        let path = root.appendingPathComponent(first.id)
        try FileManager.default.removeItem(at: path)
        try await storage.remove(first.id)
        // A late UI preference from a stale tab is not a new registration.
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        stale.chooseProduct("MyApp")
        stale.edit("late", slot: stale.selected)
        #expect(await stale.retry() == false)
        #expect(stale.conflict)
        #expect(BrowserFolder.registered(in: root, sources: storage).map(\.folder.id) == [second.id])
    }
}

@MainActor @Test func productOrderSelectionAndBuildsFollowTheSavedManifest() async throws {
    try await withFolder { root, storage in
        let manifest = """
        import PackageDescription
        let package = Package(name: "Demo", products: [
            .library(name: "Rules", targets: ["Model"]),
            .executable(name: "Garden", targets: ["App"]),
        ], dependencies: [.package(url: "https://example.invalid/Store.git", from: "1.0.0")], targets: [
            .target(name: "Model"),
            .executableTarget(name: "App", exclude: ["Ignore.swift"]),
            .executableTarget(name: "Shop", dependencies: [.product(name: "Cart", package: "Store")]),
            .executableTarget(name: "Zoo", dependencies: ["Model"]),
            .executableTarget(name: "Map", resources: [.copy("Park.json")]),
            .executableTarget(name: "Other", path: "Nested"),
        ])
        """
        let files = ["Package.swift": manifest, "Sources/App/Main.swift": mainApp,
                     "Sources/App/Ignore.swift": mainApp + "\n// excluded", "Sources/Shop/App.swift": mainApp,
                     "Sources/Zoo/App.swift": mainApp, "Sources/Map/App.swift": mainApp, "Nested/Package.swift": mainApp]
        let paths = files.keys.sorted()
        let selection = try BrowserSelection(paths.map { .init(path: "Demo/" + $0, size: files[$0]!.utf8.count) })
        let folder = try await BrowserFolder.copy(selection, in: root, sources: storage) { Data(files[paths[$0]]!.utf8) }
        #expect(await folder.select(folder.selected))
        #expect(folder.product == "Rules")
        #expect(folder.package?.products.map(\.name) == ["Rules", "Garden", "Shop", "Zoo", "Map", "Other"])
        #expect(folder.package?.dependencies.first?.products == ["Cart"])
        #expect(!folder.chooseProduct("Gone"))
        for unsupported in ["Rules", "Shop", "Zoo", "Map", "Other"] {
            #expect(folder.chooseProduct(unsupported))
            await #expect(throws: BrowserProgram.Issue.self) {
                try await BrowserProgram(.product(unsupported), in: folder)
            }
        }
        #expect(folder.chooseProduct("Garden"))
        #expect(folder.path == "Package.swift")
        let build = try await BrowserProgram(.product("Garden"), in: folder)
        #expect(build.source == "import Isomer\n" + mainApp)
        try await build.validate(in: folder)
        let other = try #require(BrowserFolder.restore(id: folder.id, in: root, sources: storage))
        #expect(await other.select(other.selected))
        #expect(other.product == "Garden")
        other.edit(manifest + "\nprint(42)", slot: other.selected)
        #expect(await other.retry())
        #expect(other.product == "")
        #expect(other.package == nil)
        await #expect(throws: BrowserProgram.Issue.self) { try await build.validate(in: folder) }
        other.edit(manifest.replacingOccurrences(of: "Garden", with: "Renamed"), slot: other.selected)
        #expect(await other.retry())
        #expect(other.product == "Rules")
        #expect(other.chooseProduct("Renamed"))
        let next = try await BrowserProgram(.product("Renamed"), in: other)
        let app = try #require(paths.firstIndex(of: "Sources/App/Main.swift"))
        #expect(try await storage.replace(other.id, app, mainApp, mainApp + "\n// elsewhere"))
        await #expect(throws: BrowserProgram.Issue.self) { try await next.validate(in: other) }
    }
}

@MainActor @Test func fileRunAndNamedPreviewsAreIsolatedAndLeaveTheEditorIntact() async throws {
    try await withFolder { root, storage in
        let source = mainApp + """

        #Preview("First") { Text("Blue") }
        #Preview("Second") { Text("Red") }
        """
        let selection = try BrowserSelection([.init(path: "Demo/App.swift", size: source.utf8.count)])
        let folder = try await BrowserFolder.copy(selection, in: root, sources: storage) { _ in Data(source.utf8) }
        #expect(await folder.select(0))
        #expect(folder.product == "")
        #expect(try folder.previews().map(\.name) == ["First", "Second"])
        let file = try await BrowserProgram(.file, in: folder)
        let first = try await BrowserProgram(.preview(0), in: folder)
        let second = try await BrowserProgram(.preview(1), in: folder)
        #expect(Set([file.project, first.project, second.project]).count == 3)
        #expect(file.source.contains("TinyApp"))
        #expect(!file.source.contains("#Preview"))
        #expect(first.source.contains("Blue") && !first.source.contains("Red"))
        #expect(second.source.contains("Red") && !second.source.contains("TinyApp"))
        #expect(folder.text == source)
        #expect(try await storage.read(folder.id, 0) == source)
        folder.edit(source + "\n// revised", slot: 0)
        #expect(!first.isCurrent(in: folder))
        #expect(await folder.retry())
        await #expect(throws: BrowserProgram.Issue.self) { try await first.validate(in: folder) }
    }
}

@MainActor @Test func moduleFilesRetainTheirScopeAndInvalidatingAnyInputPreventsLaunch() async throws {
    try await withFolder { root, storage in
        let manifest = """
        import PackageDescription
        let package = Package(name: "Demo", targets: [
            .executableTarget(name: "Sky", path: "App", sources: ["Entry.swift", "Details"]),
            .testTarget(name: "Tests")
        ])
        """
        let entry = mainApp + "\nprivate let mood = 0\n#Preview { Text(\"Example\") }"
        let view = "import SwiftUI\nprivate let mood = 1\n#Preview(\"Demo\") { Text(\"World\") }"
        let files = ["Package.swift": manifest, "App/Entry.swift": entry, "App/Details/View.swift": view,
                     "App/Ignored.swift": "#error(\"ignored\")", "Tests/Failure.swift": "#error(\"test\")"]
        let paths = files.keys.sorted()
        let selection = try BrowserSelection(paths.map { .init(path: "Sky/" + $0, size: files[$0]!.utf8.count) })
        let folder = try await BrowserFolder.copy(selection, in: root, sources: storage) { Data(files[paths[$0]]!.utf8) }
        let current = try #require(paths.firstIndex(of: "App/Details/View.swift"))
        #expect(await folder.select(current))
        let program = try await BrowserProgram(.product("Sky"), in: folder)
        let preview = try await BrowserProgram(.preview(0), in: folder)
        #expect(program.targetFiles == ["App/Details/View.swift", "App/Entry.swift"])
        #expect(preview.targetFiles == program.targetFiles)
        let app = try JSONDecoder().decode([String].self, from: Data(program.source.utf8))
        let example = try JSONDecoder().decode([String].self, from: Data(preview.source.utf8))
        #expect(app.count == 2 && example.count == 2)
        #expect(app[0].contains("mood = 1") && app[1].contains("mood = 0"))
        #expect(app[1].contains("TinyApp") && !app.joined().contains("#Preview"))
        #expect(example[0].contains("_ShakerPreview") && example[0].contains("World"))
        #expect(example[1].contains("mood = 0") && !example[1].contains("@main"))
        #expect(program.diagnostics("File0.swift:7:9: error\n  File0.swift: test\nFile1.swift:5:1: note") ==
            "App/Details/View.swift:7:9: error\n  File0.swift: test\nApp/Entry.swift:5:1: note")
        try await program.validate(in: folder)
        try await preview.validate(in: folder)
        let companion = try #require(paths.firstIndex(of: "App/Entry.swift"))
        #expect(try await storage.replace(folder.id, companion, entry, entry + "\n// saved in a second tab"))
        await #expect(throws: BrowserProgram.Issue.self) { try await program.validate(in: folder) }
        await #expect(throws: BrowserProgram.Issue.self) { try await preview.validate(in: folder) }
        #expect(folder.text == view)
    }
}

@Test func malformedAndOversizedSelectionsFailBeforeReadingContents() throws {
    func entries(_ paths: [String]) -> [BrowserSelection.Entry] { paths.map { .init(path: $0, size: 1) } }
    for path in ["../App.swift", "Demo//App.swift", "/App.swift", "App.swift", "Demo/A\\B.swift", "Demo/../\u{301}A.swift"] {
        #expect(throws: BrowserSelection.Failure.invalid) { try BrowserSelection(entries([path])) }
    }
    #expect(throws: BrowserSelection.Failure.invalid) { try BrowserSelection(entries(["A/File.swift", "B/File.swift"])) }
    #expect(throws: BrowserSelection.Failure.invalid) { try BrowserSelection(entries(["A/é.swift", "A/e\u{301}.swift"])) }
    #expect(throws: BrowserSelection.Failure.empty) { try BrowserSelection(entries(["A/.build/Generated.swift"])) }
    #expect(throws: BrowserSelection.Failure.large) {
        try BrowserSelection([.init(path: "A/Big.swift", size: 16 * 1024 * 1024 + 1)])
    }
    #expect(throws: BrowserSelection.Failure.large) {
        try BrowserSelection(entries((0...2_048).map { "A/\($0).swift" }))
    }
}

@MainActor @Test func unreadableSourceLeavesNoPartialCopy() async throws {
    try await withFolder { root, storage in
        let sources = ["Demo/A.swift", "Demo/B.swift"]
        let selection = try BrowserSelection(sources.map { .init(path: $0, size: 1) })
        for invalid in [Data(), Data([0xff]), Data([0])] {
            do {
                _ = try await BrowserFolder.copy(selection, in: root, sources: storage) { $0 == 0 ? Data("a".utf8) : invalid }
                Issue.record("A changed or non-text source must fail import")
            } catch BrowserSelection.Failure.encoding {}
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        }
        #expect(BrowserFolder.restore(id: "folder-../x", in: root, sources: storage) == nil)
    }
}
