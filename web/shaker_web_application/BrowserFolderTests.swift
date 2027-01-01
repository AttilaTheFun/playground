import Foundation
import ShakerMedia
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
            replaceChecked: { folder, slot, revision, text in
                guard self.files[folder]?.count == revision.count,
                      revision.expected.allSatisfy({ self.files[folder]?[$0.key].utf8.elementsEqual($0.value.utf8) == true }) else {
                    return false
                }
                self.files[folder]?[slot] = text
                return true
            },
            remove: { self.files[$0] = nil }
        )
    }
}

@MainActor
func withFolder(_ test: (URL, BrowserSources) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    try await test(root, TestSources().storage)
}

@MainActor @Test func omitOneImportFromTheZIPWithoutBreakingUndoOrOtherTabs() async throws {
    try await withFolder { root, _ in
        let storage = TestSources()
        var sources = storage.storage
        sources.publish = { id, publication in
            guard var files = storage.files[id], let slot = publication.slot, let value = publication.source,
                  publication.expected.allSatisfy({ files[$0.key] == $0.value }),
                  publication.paths.count == files.count + publication.values.count else { return false }
            files[slot] = value
            storage.files[id] = files + publication.values
            return true
        }
        let folder = try await BrowserFolder.create(named: "Marks", template: .album, in: root, sources: sources)
        #expect(await folder.select(folder.selected, waitForIndex: true))
        let entry = try #require(folder.content?.entries.first { $0.media == .image })
        await folder.inspect(entry)
        let before = try #require(folder.media)
        let pixels = try ImageInput.initial.render([]).bmp()
        await folder.saveMedia(.importSource(pixels), original: before)
        let imported = try #require(folder.media)
        let recipe = try #require(folder.text)
        #expect(folder.unusedImport == nil)
        await folder.saveMedia(.flatten, original: before)
        #expect(folder.contentError?.contains("No result was applied") == true)
        #expect(folder.text == recipe)
        #expect(!folder.mediaBusy)
        await folder.saveMedia(.flatten, original: imported)
        #expect(folder.contentError == nil)
        #expect(!folder.mediaBusy)
        let original = try #require(folder.unusedImport)
        let paths = folder.paths
        let full = try await BrowserPackage.archive(folder)
        var files = try ProjectArchive.files(in: full)
        #expect(files.removeValue(forKey: original.path) == pixels)
        let copy = try await BrowserPackage.archive(folder, omitting: original)
        #expect(try ProjectArchive.files(in: copy) == files)
        #expect(try await BrowserPackage.archive(folder) == full)
        #expect(folder.paths == paths)
        await folder.undoContent()
        #expect(folder.unusedImport == nil && folder.media == imported)
        await #expect(throws: ProjectMediaImport.Issue.changed) { try await BrowserPackage.archive(folder, omitting: original) }
        await folder.undoContent()
        let other = try #require(folder.paths.firstIndex(of: "Sources/CreativeAlbum/Chime.swift"))
        let old = try await sources.read(folder.id, other)
        #expect(try await sources.replace(folder.id, other, old, recipe))
        await #expect(throws: ProjectMediaImport.Issue.inUse) { try await BrowserPackage.archive(folder, omitting: original) }
        let dynamic = "let file = Bundle.module.urls(forResourcesWithExtension: nil, subdirectory: nil)"
        #expect(try await sources.replace(folder.id, other, recipe, dynamic))
        await #expect(throws: ProjectMediaImport.Issue.unknown(folder.paths[other])) {
            try await BrowserPackage.archive(folder, omitting: original)
        }
        #expect(try await sources.replace(folder.id, other, dynamic, old))
        let slot = try #require(paths.firstIndex(of: original.path))
        #expect(try await sources.replace(folder.id, slot, pixels.base64EncodedString(), "AA=="))
        await #expect(throws: ProjectMediaImport.Issue.changed) { try await BrowserPackage.archive(folder, omitting: original) }
        #expect(try await sources.read(folder.id, slot) == "AA==")
    }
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
        #expect(try await BrowserProgram(.file, in: folder).source == mainApp + "\nimport Isomer\n")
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
        for invalid in ["", ".hidden", "a:b", "a\nb", "a\u{2028}b", "a/b", "a\\(run())", "a\"\u{301}()", String(repeating: "a", count: 181)] {
            await #expect(throws: ProjectTemplate.Failure.invalidName) {
                _ = try await BrowserFolder.create(named: invalid, template: .toolkit, in: root, sources: storage)
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        let folder = try await BrowserFolder.create(named: "New café (2)", template: .app, in: root, sources: storage)
        #expect(folder.paths == ["Editor.swift", "Package.swift", "Sources/MyApp/App.swift"])
        #expect(folder.path == "Sources/MyApp/App.swift")
        #expect(await folder.select(folder.selected))
        #expect(folder.product == "MyApp")
        #expect(folder.package?.name == "New café (2)")
        #expect(folder.package?.dependencies.isEmpty == true)
        let template = try #require(folder.text)
        #expect(try await BrowserProgram(.product("MyApp"), in: folder).source == BrowserProgram.application(template))
        let edit = template.replacingOccurrences(of: "Hello, world!", with: "Example")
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
        let first = try await BrowserFolder.create(named: "First", template: .app, in: root, sources: storage)
        let second = try await BrowserFolder.create(named: "Second", template: .app, in: root, sources: storage)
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

@MainActor @Test func openingAProductFindsItsPreviewAndRestoresAManualFileChoice() async throws {
    try await withFolder { root, storage in
        let helper = "Sources/Client/App.swift"
        let entry = "Sources/Client/Showcase.swift"
        let files = [
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Lab", products: [
                .executable(name: "Garden", targets: ["Client"])
            ], targets: [.target(name: "Shared"), .executableTarget(name: "Client", dependencies: ["Shared"])])
            """,
            "Sources/Shared/App.swift": "#Preview { Leaf() }",
            helper: "struct Garden {} // @main #Preview",
            entry: mainApp + "\n#Preview { Text(\"Leaf\") }"
        ]
        let paths = files.keys.sorted()
        let selection = try BrowserSelection(paths.map { .init(path: "Lab/" + $0, size: files[$0]!.utf8.count) })
        let folder = try await BrowserFolder.copy(selection, in: root, sources: storage) { Data(files[paths[$0]]!.utf8) }
        #expect(await folder.select(folder.selected, waitForIndex: true))
        let product = try #require(folder.package?.products.first)
        let slot = try #require(folder.productFile(product))
        #expect(await folder.select(slot, waitForIndex: true))
        #expect(folder.path == entry)
        let manual = try #require(folder.paths.firstIndex(of: helper))
        #expect(await folder.select(manual, waitForIndex: true))
        #expect(folder.chooseProduct(product.name))
        #expect(folder.path == helper)
        let other = try #require(BrowserFolder.restore(id: folder.id, in: root, sources: storage))
        #expect(await other.select(other.selected, waitForIndex: true))
        #expect(other.path == helper)
        #expect(other.text == files[helper])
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
        // A person can reorder the products in their installed copy.
        // Its installation receipt must never override the manifest.
        let installed = try BrowserFolder.examplesCopy(id: "folder-" + UUID().uuidString,
                                                       paths: paths, initialFile: "Package.swift",
                                                       in: root, sources: storage)
        try await storage.create(installed.id, paths.map { files[$0]! })
        #expect(await installed.select(installed.selected))
        #expect(installed.product == "Rules")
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
        #expect(build.source == mainApp + "\nimport Isomer\n")
        // Garden is a single-file product. Its entry differs from the
        // compiler's name and the user is looking at Package.swift.
        #expect(build.targetFiles.isEmpty)
        #expect(build.diagnostics("App.swift:3:5: error\n  App.swift: message\nFile0.swift:1: note") ==
            "Sources/App/Main.swift:3:5: error\n  App.swift: message\nFile0.swift:1: note")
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

@MainActor @Test func commandsKeepExactSourcesAndChooseTheDeclaredEntryPoint() async throws {
    try await withFolder { root, storage in
        let manifest = """
        import PackageDescription
        let package = Package(name: "Walks", products: [
            .executable(name: "Summarize", targets: ["Counts"]),
            .executable(name: "Compare", targets: ["Filter"]),
            .executable(name: "Viewer", targets: ["Board"]),
            .executable(name: "Sort", targets: ["Missing"]),
        ], targets: [
            .executableTarget(name: "Counts"), .executableTarget(name: "Filter"),
            .executableTarget(name: "Board"), .executableTarget(name: "Missing"),
        ])
        """
        let helper = "// @main struct Ignore: App {}\nlet count = 10"
        let text = #"print("@main", count)"#
        let annotated = "import SwiftUI\n@main struct App { static func main() { print(2) } }"
        let files = [
            "Package.swift": manifest, "Sources/Counts/Value.swift": helper, "Sources/Counts/main.swift": text,
            "Sources/Filter/Run.swift": annotated, "Sources/Board/App.swift": mainApp,
            "Sources/Missing/A.swift": "let a = 1", "Sources/Missing/B.swift": "let b = 2",
        ]
        let archive = try ProjectExport.zip(files.mapValues { Data($0.utf8) })
        let folder = try await BrowserPackage(archive).copy(in: root, sources: storage)
        #expect(await folder.select(folder.selected))
        #expect(folder.chooseProduct("Summarize"))
        let build = try await BrowserProgram(.product("Summarize"), in: folder)
        let entry = try #require(build.commandMain)
        #expect(build.targetFiles[Int(entry)] == "Sources/Counts/main.swift")
        #expect(build.diagnostics("main.swift:3: error") == "Sources/Counts/main.swift:3: error")
        let input = try JSONDecoder().decode([String].self, from: Data(build.source.utf8))
        #expect(input == build.targetFiles.compactMap { files[$0] })
        try await build.validate(in: folder)
        let slot = try #require(folder.paths.firstIndex(of: "Sources/Counts/Value.swift"))
        #expect(try await storage.replace(folder.id, slot, helper, "let count = 2"))
        await #expect(throws: BrowserProgram.Issue.self) { try await build.validate(in: folder) }

        #expect(folder.chooseProduct("Compare"))
        let command = try await BrowserProgram(.product("Compare"), in: folder)
        #expect(command.commandMain == -1)
        #expect(try JSONDecoder().decode([String].self, from: Data(command.source.utf8)) == [annotated])
        #expect(folder.chooseProduct("Viewer"))
        let gui = try await BrowserProgram(.product("Viewer"), in: folder)
        #expect(gui.commandMain == nil)
        #expect(gui.source == mainApp + "\nimport Isomer\n")
        #expect(folder.chooseProduct("Sort"))
        await #expect(throws: BrowserProgram.Issue.self) { try await BrowserProgram(.product("Sort"), in: folder) }
    }
}

@MainActor @Test func browserModulesAreBoundedAndInvalidateTogether() async throws {
    struct Input: Decodable {
        struct Module: Decodable {
            struct Resource: Decodable {
                var path: String
                var data: Data
            }
            var name: String
            var count: Int
            var resources: [Resource]
            var sdk: [String]
        }
        var files: [String]
        var modules: [Module]
    }
    try await withFolder { root, storage in
        let manifest = """
        import PackageDescription
        let package = Package(name: "Tools", products: [
            .executable(name: "Read", targets: ["Tool"]),
            .library(name: "Share", targets: ["Kit"]),
        ], dependencies: [.package(url: "https://github.com/AttilaTheFun/shaker.git", exact: "0.74.1")], targets: [
            .target(name: "Info", resources: [.copy("Resources")]),
            .target(name: "Kit", dependencies: ["Info", .product(name: "ShakerGeometry", package: "shaker")]),
            .executableTarget(name: "Tool", dependencies: ["Kit", "Info"]),
            .executableTarget(name: "Display", dependencies: ["Kit"]),
            .target(name: "Cycle", dependencies: ["Cycle"]),
            .target(name: "Bad", dependencies: ["Tool"])
        ])
        """
        let info = "Sources/Info/Info.swift"
        let bytes = Data([0, 255, 0, 128])
        let leaf = "Sources/Info/Resources/Name.bin"
        var files = [
            "Package.swift": manifest, info: "public enum Info {}",
            "Sources/Kit/Kit.swift": "import Info\nimport ShakerGeometry",
            "Sources/Tool/main.swift": "import Kit\nprint(1)",
            "Sources/Display/Screen.swift": mainApp + "\n#Preview { Text(\"Contents\") }",
            "Tests/A.swift": "#error(\"Unused\")",
        ].mapValues { Data($0.utf8) }
        files[leaf] = bytes
        @MainActor func copy(_ source: [String: Data]) async throws -> BrowserFolder {
            let folder = try await BrowserPackage(ProjectExport.zip(source)).copy(in: root, sources: storage)
            #expect(await folder.select(folder.selected))
            return folder
        }
        let folder = try await copy(files)
        let package = try #require(folder.package)
        #expect(package.sourceTarget(containing: info) == "Info")
        #expect(package.sourceTarget(containing: leaf) == nil)
        #expect(package.localTargets(requiredBy: "Tool") == ["Info", "Kit", "Tool"])
        for invalid in ["Cycle", "Bad", "Missing"] { #expect(package.localTargets(requiredBy: invalid) == nil) }
        let build = try await BrowserProgram(.product("Read"), in: folder)
        #expect(build.commandMain == 2)
        let snapshot = try JSONDecoder().decode(Input.self, from: Data(build.source.utf8))
        #expect(snapshot.modules.map(\.name) == ["Info", "Kit", "Tool"])
        #expect(snapshot.modules[0].resources.first?.path == "Resources/Name.bin")
        #expect(snapshot.modules[0].resources.first?.data == bytes)
        #expect(snapshot.modules[1].sdk == ["ShakerGeometry"])
        #expect(snapshot.files.count == 3 && snapshot.files.last == "import Kit\nprint(1)")
        #expect(build.diagnostics("File0.swift:3: error") == info + ":3: error")
        let app = try #require(folder.paths.firstIndex(of: "Sources/Display/Screen.swift"))
        #expect(await folder.select(app))
        let preview = try await BrowserProgram(.preview(0), in: folder)
        #expect(folder.product == "Read")
        #expect(preview.commandMain == nil)
        #expect(preview.targetFiles == [info, "Sources/Kit/Kit.swift", "Sources/Display/Screen.swift"])
        try await preview.validate(in: folder)
        let resource = try #require(folder.paths.firstIndex(of: leaf))
        #expect(try await storage.replace(folder.id, resource, bytes.base64EncodedString(), "MA=="))
        await #expect(throws: BrowserProgram.Issue.self) { try await preview.validate(in: folder) }
        files["Package.swift"] = Data(manifest.replacingOccurrences(of: "0.74.1", with: "0.75.1").utf8)
        let current = try await copy(files)
        let currentBuild = try await BrowserProgram(.product("Read"), in: current)
        #expect(currentBuild.targetFiles == build.targetFiles)
        #expect(current.chooseProduct("Share"))
        #expect(current.canBuildLibrary)
        files["Package.swift"] = Data(manifest.replacingOccurrences(of: "0.74.1", with: "0.75.1")
            .replacingOccurrences(of: "ShakerGeometry", with: "ShakerEditor").utf8)
        let outsideSDK = try await copy(files)
        #expect(outsideSDK.chooseProduct("Share"))
        #expect(!outsideSDK.canBuildLibrary)
        await #expect(throws: BrowserProgram.Issue.self) { try await BrowserProgram(.product("Share"), in: outsideSDK) }
        for pin in ["0.74.0", "0.75.0", "0.75.2"] {
            files["Package.swift"] = Data(manifest.replacingOccurrences(of: "0.74.1", with: pin).utf8)
            let other = try await copy(files)
            await #expect(throws: BrowserProgram.Issue.self) { try await BrowserProgram(.product("Read"), in: other) }
        }
        files["Package.swift"] = Data(manifest.utf8)
        files[leaf] = nil
        let missing = try await copy(files)
        await #expect(throws: BrowserProgram.Issue.self) { try await BrowserProgram(.product("Read"), in: missing) }
    }
}

@MainActor @Test func libraryBuildUsesOneTargetAndItsModuleNameWithoutAnEntryPoint() async throws {
    try await withFolder { root, storage in
        let manifest = """
        import PackageDescription
        let package = Package(name: "Test", products: [
            .library(name: "Rules", targets: ["Model"]),
            .library(name: "Both", targets: ["Model", "Kit"]),
            .library(name: "Tools", targets: ["Kit"]),
        ], targets: [
            .target(name: "Model", exclude: ["Unused.swift"]),
            .target(name: "Kit")
        ])
        """
        let files = [
            "Package.swift": manifest, "Sources/Model/First.swift": "public let answer = value",
            "Sources/Model/Second.swift": "let value = 42",
            "Sources/Model/Unused.swift": "#error(\"Excluded\")", "Sources/Kit/Only.swift": "public let scale = 3",
        ]
        let archive = try ProjectExport.zip(files.mapValues { Data($0.utf8) })
        let folder = try await BrowserPackage(archive).copy(in: root, sources: storage)
        #expect(await folder.select(folder.selected))
        #expect(folder.canBuildLibrary)
        let build = try await BrowserProgram(.product("Rules"), in: folder)
        #expect(build.libraryModule == "Model")
        #expect(build.targetFiles == ["Sources/Model/First.swift", "Sources/Model/Second.swift"])
        #expect(build.diagnostics("File0.swift:1:2: error") == "Sources/Model/First.swift:1:2: error")
        let input = try JSONDecoder().decode([String].self, from: Data(build.source.utf8))
        #expect(input == ["public let answer = value", "let value = 42"])
        try await build.validate(in: folder)
        #expect(folder.chooseProduct("Both"))
        #expect(!folder.canBuildLibrary)
        await #expect(throws: BrowserProgram.Issue.self) { try await build.validate(in: folder) }
        await #expect(throws: BrowserProgram.Issue.self) { try await BrowserProgram(.product("Both"), in: folder) }
        #expect(folder.chooseProduct("Tools"))
        let single = try await BrowserProgram(.product("Tools"), in: folder)
        #expect(single.libraryModule == "Kit")
        #expect(single.targetFiles == ["Sources/Kit/Only.swift"])
        #expect(single.source == "[\"public let scale = 3\"]")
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

@Test func previewLocationsSkipCommentsAndPreserveSourceOrder() {
    let text = "// #Preview { A() }\r\nlet name = \"#Preview\"\r\n#Preview(\"Blue\") { V() }\r\n\r\n#Preview { T() }"
    #expect(BrowserProgram.previewLocations(text) == [
        .init(index: 0, name: "Blue", line: 3), .init(index: 1, name: "Preview 2", line: 5),
    ])
    #expect(BrowserProgram.previewLocations("#Preview {}").isEmpty)
    #expect(BrowserProgram.previewLocations("#if DEBUG\n#Preview { V() }\n#endif").isEmpty)
}

@MainActor @Test func previewUsesTheSourceTargetIndependentOfRunSelection() async throws {
    try await withFolder { root, storage in
        let manifest = """
        import PackageDescription
        let package = Package(name: "Demo", targets: [
            .executableTarget(name: "App"),
            .target(name: "Helpers", exclude: ["Excluded.swift"]),
            .testTarget(name: "HelperTests")
        ])
        """
        let view = "import SwiftUI\n#Preview(\"Greeting\") { Text(message) }"
        let files = ["Package.swift": manifest, "Sources/App/App.swift": mainApp,
                     "Sources/Helpers/Words.swift": "let message = \"Garden\"",
                     "Sources/Helpers/Display.swift": view, "Sources/Helpers/Excluded.swift": "#error(\"ignore\")",
                     "Tests/HelperTests/Test.swift": "#error(\"ignore\")"]
        let archive = try ProjectExport.zip(files.mapValues { Data($0.utf8) })
        let folder = try await BrowserPackage(archive).copy(in: root, sources: storage)
        let slot = try #require(folder.paths.firstIndex(of: "Sources/Helpers/Display.swift"))
        #expect(await folder.select(slot, waitForIndex: true))
        #expect(folder.product == "App")
        #expect(folder.content?.previews[folder.path]?.first?.line == 2)
        let preview = try await BrowserProgram(.preview(0), in: folder)
        #expect(preview.targetFiles == ["Sources/Helpers/Display.swift", "Sources/Helpers/Words.swift"])
        #expect(preview.source.contains("Garden"))
        #expect(folder.product == "App")
        let run = try await BrowserProgram(.product("App"), in: folder)
        #expect(run.source == mainApp + "\nimport Isomer\n")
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

@MainActor @Test func inspectorRewritesOneFileAndRejectsCrossTabChanges() async throws {
    try await withFolder { root, sources in
        let model = """
        @Editable struct Planet {
            @Editable(value: 9.81, range: 0...20) var gravity: Float
            @Editable(value: true) var visible: Bool
        }
        """
        let call = "#Editor(\"Home\") { Planet() }"
        let archive = try ProjectExport.zip([
            "Package.swift": "import PackageDescription\nlet package = Package(name: \"Test\", targets: [.executableTarget(name: \"App\")])",
            "Editor.swift": "import ShakerEditorDescription\nlet editors = EditorConfiguration(editors: [.source], navigator: .content)",
            "Sources/App/Model.swift": model,
            "Sources/App/Page.swift": call,
            "Sources/Other/Other.swift": "#Editor(\"Moon\") { Planet() }",
        ].mapValues { Data($0.utf8) })
        let folder = try await BrowserPackage(archive).copy(in: root, sources: sources)
        #expect(await folder.select(folder.selected))
        await folder.loadContent()
        #expect(folder.showContent)
        #expect(folder.content?.index.sites.map(\.name) == ["Home", "Moon"])
        let site = try #require(folder.content?.entries.first)
        await folder.inspect(site)
        #expect(folder.text == call)
        await folder.editContent(.setOverride("10"), site: site.id, field: "gravity")
        #expect(folder.text?.contains("Planet(gravity: 10)") == true)
        #expect(folder.saved && folder.canUndo)
        await folder.undoContent()
        #expect(folder.text == call)
        #expect(folder.isRedo)
        await folder.undoContent()
        #expect(folder.site?.fields.first?.value == "10")
        await folder.editContent(.removeOverride, site: site.id, field: "gravity")
        #expect(folder.text == call)
        await folder.editContent(.setDefault("4"), site: site.id, field: "gravity")
        let slot = try #require(folder.paths.firstIndex(of: "Sources/App/Model.swift"))
        let changed = try await sources.read(folder.id, slot)
        #expect(changed == model.replacingOccurrences(of: "9.81", with: "4"))
        #expect(try await sources.replace(folder.id, slot, changed, "// Other tab"))
        await folder.editContent(.setOverride("12"), site: site.id, field: "gravity")
        #expect(folder.contentError != nil)
        #expect(try await sources.read(folder.id, folder.selected) == call)
        #expect(try await sources.read(folder.id, slot) == "// Other tab")
        #expect(try await sources.replace(folder.id, folder.selected, call, "// New source"))
        #expect(await folder.select(folder.selected))
        await folder.loadContent()
        #expect(folder.text == "// New source")
        #expect(folder.contentError == nil)
        #expect(!folder.canUndo)
    }
}

@MainActor @Test func studioLinksSharedDeclarationsOutsideTheSelectedProduct() async throws {
    try await withFolder { root, sources in
        let scene = """
        enum Table {
            static func display() -> Scene {
                Scene("Table") {
                    Node("base", geometry: .box(size: [1, 0.3, 2]))
                    Vase(height: 0.43, base: 0.08, neck: 0.049).positioned([0, 1, 0])
                }
            }
        }
        """
        let declarations = "import Exhibit\n#Editor(\"Pottery\") { Table.display() }"
        let archive = try ProjectExport.zip([
            "Package.swift": "import PackageDescription\nlet package = Package(name: \"Demo\", targets: [.executableTarget(name: \"App\"), .executableTarget(name: \"Exhibit\")])",
            "Sources/App/App.swift": "// app",
            "Sources/Exhibit/Display.swift": scene,
            "Sources/Editors/Links.swift": declarations,
        ].mapValues { Data($0.utf8) })
        let folder = try await BrowserPackage(archive).copy(in: root, sources: sources)
        #expect(await folder.select(folder.selected))
        await folder.loadContent()
        #expect(folder.product == "App")
        let links = try #require(folder.content?.entries(in: "Sources/Editors/Links.swift"))
        #expect(links.map(\.name) == ["Pottery"])
        let link = try #require(links.first)
        #expect(link.line(in: "Sources/Editors/Links.swift") == 2)
        #expect(link.line(in: "Sources/Exhibit/Display.swift") == 5)
        #expect(link.modelType == "vase")
        await folder.inspect(link)
        let previous = try #require(folder.studio)
        try await folder.editStudio(previous.setting("height", to: 0.5), original: previous)
        #expect(folder.text == scene.replacingOccurrences(of: "0.43", with: "0.5"))
        #expect(folder.product == "App")
        let slot = try #require(folder.paths.firstIndex(of: "Sources/Editors/Links.swift"))
        #expect(try await sources.read(folder.id, slot) == declarations)
    }
}

@MainActor @Test func invalidCompanionsFallBackToEditableObjectsAndRemainImmutable() async throws {
    try await withFolder { root, sources in
        let model = """
        enum Table {
            static func display() -> Scene {
                Scene("Table") { Vase(height: 0.43, base: 0.08, neck: 0.049) }
            }
        }
        """
        let file = "Resources/Exhibit/Studio/Table.display.json"
        for bytes in [Data("{}".utf8), Data(repeating: 32, count: StudioDocument.companionByteLimit + 1)] {
            let archive = try ProjectExport.zip([
                "Package.swift": Data("import PackageDescription\nlet package = Package(name: \"Demo\", targets: [.executableTarget(name: \"App\")])".utf8),
                "Sources/Exhibit/Model.swift": Data(model.utf8),
                "Sources/Editors/Links.swift": Data("import Exhibit\n#Editor(\"Pottery\") { Table.display() }".utf8),
                file: bytes,
            ])
            let folder = try await BrowserPackage(archive).copy(in: root, sources: sources)
            #expect(await folder.select(folder.selected, waitForIndex: true))
            let link = try #require(folder.content?.entries.first)
            #expect(link.declaration?.companionPath == file)
            await folder.inspect(link)
            let studio = try #require(folder.studio)
            #expect(studio.companion == nil)
            #expect(folder.contentError?.contains("Showing editable objects only") == true)
            try await folder.editStudio(studio.setting("height", to: 0.54), original: studio)
            #expect(folder.text == model.replacingOccurrences(of: "0.43", with: "0.54"))
            let saved = try await BrowserPackage.archive(folder)
            #expect(try ProjectArchive.files(in: saved)[file] == bytes)
        }
    }
}

@MainActor @Test func studioEditsOnlyTheChosenGeometryAndPreservesNamesAcrossFiles() async throws {
    try await withFolder { root, sources in
        let declaration = "Vase(height: 0.43, base: 0.08, neck: 0.049).positioned([0, 1, 0])"
        let archive = try ProjectExport.zip([
            "Package.swift": "import PackageDescription\nlet package = Package(name: \"Demo\", targets: [.executableTarget(name: \"Demo\")])",
            "Sources/Demo/One.swift": declaration,
            "Sources/Demo/Two.swift": declaration,
        ].mapValues { Data($0.utf8) })
        let folder = try await BrowserPackage(archive).copy(in: root, sources: sources)
        #expect(await folder.select(folder.selected))
        await folder.loadContent()
        let entries = try #require(folder.content?.entries)
        #expect(entries.count == 2)
        #expect(Set(entries.map(\.id)).count == 2)
        let entry = try #require(entries.last)
        await folder.inspect(entry)
        let original = try #require(folder.studio)
        let edited = try original.setting("height", to: 0.49)
        await folder.editStudio(edited, original: original)
        #expect(folder.text == declaration.replacingOccurrences(of: "0.43", with: "0.49"))
        let first = try #require(folder.paths.firstIndex(of: "Sources/Demo/One.swift"))
        #expect(try await sources.read(folder.id, first) == declaration)
        #expect(folder.studio?.objects.first?["height"] == 0.49)
        await folder.undoContent()
        #expect(folder.text == declaration)
        #expect(folder.studio?.objects.first?["height"] == 0.43)
    }
}

@MainActor @Test func staleDeckOffersRefreshBeforeLeavingTheReview() async throws {
    try await withFolder { root, sources in
        let initial = Deck(slides: [Slide(notes: "Original")])
        let saved = Deck(slides: [Slide(notes: "Another tab")])
        let draft = Deck(slides: [Slide(notes: "Incoming")])
        let package = try BrowserPackage(files: [
            "Package.swift": Data("import PackageDescription\nlet package = Package(name: \"Demo\", targets: [.target(name: \"Demo\")])".utf8),
            "Sources/Demo/Slides.swift": Data(try initial.swiftSource().utf8),
        ])
        let folder = try await package.copy(in: root, sources: sources)
        #expect(await folder.select(folder.selected, waitForIndex: true))
        await folder.inspect(try #require(folder.content?.entries.first))
        let revision = folder.revision
        let editor = try #require(folder.inspecting)
        #expect(try await sources.replace(folder.id, folder.selected, initial.swiftSource(), saved.swiftSource()))
        do {
            try await folder.publishMedia(draft.swiftSource(), revision: revision)
            Issue.record("Published over another tab's changes")
        } catch EditableSource.Failure.stale { }
        #expect(folder.inspecting == editor && folder.media == .deck(initial))
        #expect(folder.contentError?.contains("Refresh") == true)
        #expect(folder.saved && !folder.writingContent)
        #expect(await folder.select(folder.selected, waitForIndex: true))
        #expect(folder.inspecting == nil && folder.contentError == nil)
        #expect(try folder.text == saved.swiftSource())
    }
}

@MainActor @Test func mediaEffectsFreezeAndUndoPreserveOriginalsAndUnrelatedSources() async throws {
    try await withFolder { root, sources in
        let recipe = ImageRecipe(source: .gradient(width: 6, height: 8, first: 42, last: 191))
        let picture = try MediaDocument.image(recipe).swiftSource()
        let audio = try MediaDocument.audio(AudioRecipe()).swiftSource()
        let archive = try ProjectExport.zip([
            "Package.swift": "import PackageDescription\nlet package = Package(name: \"Demo\", targets: [.executableTarget(name: \"Demo\")])",
            "Sources/Demo/Art.swift": picture,
            "Sources/Demo/Chime.swift": audio,
        ].mapValues { Data($0.utf8) })
        let folder = try await BrowserPackage(archive).copy(in: root, sources: sources)
        #expect(await folder.select(folder.selected))
        await folder.loadContent()
        let entries = try #require(folder.content?.entries)
        #expect(entries.map(\.name) == ["Art", "Chime"])
        await folder.inspect(try #require(entries.first))
        #expect(folder.media == .image(recipe))
        let edited = try recipe.replacing(effects: [.rotateRight]).freeze()
        await folder.editMedia(.image(edited), original: .image(recipe))
        #expect(folder.media == .image(edited))
        #expect(edited.source == recipe.source)
        #expect(edited.isFrozen)
        await folder.undoContent()
        #expect(folder.text == picture)
        #expect(folder.media == .image(recipe))
        await folder.inspect(try #require(entries.last))
        #expect(folder.media == .audio(AudioRecipe()))
        await folder.editMedia(.image(edited), original: .image(recipe))
        #expect(folder.text == audio)
        #expect(try await BrowserPackage.archive(folder) == archive)
    }
}

@MainActor @Test func freezingDrawingRespectsProjectLimitBeforeWriting() async throws {
    let source = "Sources/Demo/Art.swift"
    let x = Double.leastNormalMagnitude
    let commands: [VectorCommand] = [.move(x, x)]
        + Array(repeating: .quad(x, x, x, x), count: VectorImage.commandLimit - 2) + [.close]
    let vector = VectorImage(width: 1, height: 1, paths: [.init(fill: 0xffffff, commands: commands)])
    let recipe = ImageRecipe(source: .vector(vector))
    let frozen = try MediaDocument.image(recipe.freeze())
    let before = try MediaDocument.image(recipe).swiftSource()
    let after = try frozen.swiftSource()
    let manifest = Data("import PackageDescription\nlet package = Package(name: \"Art\")".utf8)
    let room = 16 * 1024 * 1024 - manifest.count - after.utf8.count
    for extra in 0...1 {
        try await withFolder { root, storage in
            let package = try BrowserPackage(files: [
                "Package.swift": manifest,
                source: Data(before.utf8),
                "Resources/Photo.png": Data(repeating: 0, count: room + extra),
            ])
            let copied = try await package.copy(in: root, sources: storage, initialFile: source)
            // A restored tab must also count immutable bytes outside the active recipe.
            let folder = extra == 0 ? copied :
                try #require(BrowserFolder.restore(id: copied.id, in: root, sources: storage))
            #expect(await folder.select(folder.selected, waitForIndex: true))
            await folder.inspect(try #require(folder.content?.entries.first))
            let revision = folder.revision
            let slot = folder.selected
            await folder.editMedia(frozen, original: .image(recipe))
            let canUndo = folder.canUndo
            if extra == 0 {
                #expect(canUndo)
                let saved = try await storage.read(folder.id, slot)
                let equal = saved.utf8.elementsEqual(after.utf8)
                #expect(equal)
                await folder.undoContent()
            } else {
                #expect(folder.revision == revision)
                #expect(!canUndo)
                #expect(folder.contentError?.contains("16 MiB") == true)
            }
            let saved = try await storage.read(folder.id, slot)
            let unchanged = saved.utf8.elementsEqual(before.utf8) && folder.text?.utf8.elementsEqual(before.utf8) == true
            #expect(unchanged)
        }
    }
}

@Test func largeRecipesAreSeparateFromTheEditableModelScanner() throws {
    let image = try MediaDocument.image(ImageRecipe()).swiftSource()
    let files = [
        0: image + String(repeating: " ", count: 4 * 1024 * 1024),
        1: try MediaDocument.audio(AudioRecipe()).swiftSource(),
        2: "@Editable struct Planet { @Editable(value: 1) var mass: Int }",
        3: "#Editor(\"Home\") { Planet() }",
    ]
    let paths = ["Large.swift", "Chime.swift", "Planet.swift", "Scene.swift"]
    let content = BrowserContent(configuration: .init(editors: [.audio]), files: files,
                                 paths: paths, members: Set(paths))
    #expect(content.entries.map(\.name) == ["Chime", "Home"])
    #expect(content.index.sites.first?.fields.first?.name == "mass")
    #expect(!content.configuration.allowsSource)
    #expect(content.modelSources.count == 2)
    #expect(content.files.count == 4)
}

@MainActor @Test func browserNewMediaFollowsTheProjectEditorList() async throws {
    try await withFolder { root, sources in
        var files = try ProjectTemplate.workshop.files(named: "Bench")
        for enabled in [false, true] {
            if enabled { files.removeValue(forKey: "Editor.swift") } // Standard editors.
            let folder = try await BrowserPackage(ProjectExport.zip(files)).copy(in: root, sources: sources)
            #expect(await folder.select(folder.selected))
            await folder.loadContent()
            try #require(folder.content != nil)
            if enabled {
                let location = try #require(folder.mediaLocations.first)
                #expect(try folder.mediaOptions(at: location) == [.gradient, .tone, .deck, .document, .spreadsheet])
            } else {
                #expect(folder.mediaLocations.isEmpty)
            }
        }
    }
}

@MainActor @Test func resourceBackedRecipesResolveFromTheirOwnPackageAndCheckUndoInputs() async throws {
    try await withFolder { root, sources in
        let path = "Sources/Demo/Resources/Tile.bmp"
        let recipe = "Sources/Demo/Photo.swift"
        let pixels = try RGBImage(width: 1, height: 1, pixels: [0, 12, 254])
        let image = MediaDocument.image(ImageRecipe(source: .resource(path)))
        var files = [
            "Package.swift": Data("import PackageDescription\nlet package = Package(name: \"Demo\", products: [.library(name: \"Demo\", targets: [\"Demo\"])], targets: [.target(name: \"Demo\")])".utf8),
            recipe: Data(try image.swiftSource().utf8),
        ]
        @MainActor func open(_ files: [String: Data]) async throws -> BrowserFolder {
            let folder = try await BrowserPackage(ProjectExport.zip(files)).copy(in: root, sources: sources)
            #expect(await folder.select(folder.selected))
            await folder.loadContent()
            await folder.inspect(try #require(folder.content?.entries.first))
            return folder
        }
        let missing = try await open(files)
        #expect(missing.media == nil)
        #expect(missing.contentError != nil)
        files[path] = pixels.bmp()
        let folder = try await open(files)
        guard case .image(let original) = folder.media else { Issue.record("No resolved image"); return }
        #expect(try original.render() == pixels)
        let cache = try MediaAsset(.freeze, document: .image(original.replacing(effects: [.invert])),
                                   path: "Sources/Demo/Resources/Cache.bmp")
        var cached = files
        cached[recipe] = Data(try cache.document.swiftSource().utf8)
        let incomplete = try await open(cached)
        #expect(incomplete.contentError != nil && incomplete.media == nil)
        cached[cache.path] = cache.bytes
        let pair = try await open(cached)
        let loaded = try #require(pair.media)
        #expect(loaded.resourcePaths == [path, cache.path])
        guard case .image(let cachedImage) = loaded else { Issue.record("No frozen image"); return }
        #expect(try cachedImage.render().bmp() == cache.bytes)
        let cacheSlot = try #require(pair.paths.firstIndex(of: cache.path))
        #expect(try await sources.replace(pair.id, cacheSlot, cache.bytes.base64EncodedString(), ""))
        await pair.editMedia(.image(original), original: loaded)
        #expect(pair.contentError != nil && pair.media == loaded)

        let frozen = try original.replacing(effects: [.invert]).freeze()
        await folder.editMedia(.image(frozen), original: .image(original))
        #expect(folder.media == .image(frozen))
        await folder.editMedia(.image(try frozen.flatten()), original: .image(frozen))
        #expect(folder.media?.resourcePath == nil)
        let changed = try await BrowserPackage.archive(folder)
        let saved = try ProjectArchive.files(in: changed)
        #expect(saved[path] == files[path])
        #expect(saved[recipe] != files[recipe])
        await folder.undoContent()
        #expect(folder.media == .image(frozen))
        let slot = try #require(folder.paths.firstIndex(of: path))
        #expect(try await sources.replace(folder.id, slot, pixels.bmp().base64EncodedString(), ""))
        await folder.undoContent()
        #expect(folder.contentError != nil)
        #expect(folder.media == .image(frozen))
    }
}
