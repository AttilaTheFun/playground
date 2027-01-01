import Foundation
import ShakerMedia
import Testing

private let browserFiles = [
    "Package.swift": """
        import PackageDescription
        let package = Package(name: "Tiny", products: [
            .executable(name: "Larger", targets: ["Kit"]),
            .executable(name: "Small", targets: ["Demo"])
        ], targets: [
            .executableTarget(name: "Kit", dependencies: ["Demo"]),
            .executableTarget(name: "Demo")
        ])
        """,
    "Package.resolved": "{}",
    "README.md": "Read this first",
    "Sources/Demo/App.swift": """
        import SwiftUI
        @main struct Demo: App {
            var body: some Scene { WindowGroup { Text(greeting) } }
        }

        #Preview { Text(greeting) }
        """,
    "Sources/Demo/Greeting.swift": "let greeting = \"Hello\"",
    "Sources/Kit/Main.swift": "// Never included",
    "Tests/Other.swift": "// Tests stay in the archive",
].mapValues { Data($0.utf8) }

@MainActor @Test func allNewPackagesOpenTheFirstProductsSourceAndExportExactTemplateBytes() async throws {
    try await withFolder { root, storage in
        for template in ProjectTemplate.allCases {
            let folder = try await BrowserFolder.create(named: "Field Guide", template: template,
                                                        in: root, sources: storage)
            #expect(await folder.select(folder.selected, waitForIndex: true))
            let package = try #require(folder.package)
            let first = try #require(package.products.first)
            #expect(folder.product == first.name)
            #expect(package.sourceTarget(containing: folder.path) == first.targets.first)
            let album = template == .album || template == .albumWithSource
            let creative = album || [.workshop, .deck, .document, .spreadsheet].contains(template)
            #expect(folder.content?.configuration.navigator == (creative ? .content : .files))
            if album {
                #expect(folder.content?.configuration.allowsSource == (template == .albumWithSource))
                #expect(folder.content?.entries.contains { $0.name == "Sun Ring" } == true)
                #expect(folder.content?.entries.contains { $0.name == "Chime" } == true)
                #expect(folder.content?.entries.contains { $0.name == "Daybreak" } == true)
            }
            let files = try template.files(named: "Field Guide")
            #expect(try ProjectArchive.files(in: await BrowserPackage.archive(folder)) == files)
            for product in package.products {
                #expect(folder.chooseProduct(product.name))
                if creative {
                    // The browser edits these declarations and resources directly.
                    // SwiftPM resolves the authoring libraries for a native build.
                    let library = switch template {
                    case .document: "Writing"
                    case .spreadsheet: "Sheets"
                    case .deck: "Slides"
                    case .workshop: "Designs"
                    default: "CreativeAlbum"
                    }
                    #expect(product.name == library && product.kind == .library)
                    await #expect(throws: BrowserProgram.Issue.self) {
                        try await BrowserProgram(.product(product.name), in: folder)
                    }
                    continue
                }
                let plan = try await BrowserProgram(.product(product.name), in: folder)
                try await plan.validate(in: folder)
                #expect((plan.commandMain != nil) == (product.name == "MyCLI"))
                #expect((plan.libraryModule != nil) == (product.kind == .library))
                if template == .toolkit {
                    let graph = try JSONDecoder().decode(BrowserProgram.Snapshot.self, from: Data(plan.source.utf8))
                    let library = try #require(graph.modules.first)
                    #expect(library.name == "ProjectLibrary")
                    let message = try #require(library.resources.first)
                    #expect(message.path == "ProjectLibrary/Message.txt")
                    #expect(Data(base64Encoded: message.data) == Data("Hello".utf8))
                }
            }
        }
    }
}

@MainActor @Test func deckImportsAsOneSwiftEditAndKeepsItsOwnUndoAcrossAStaleUpdate() async throws {
    try await withFolder { root, storage in
        let folder = try await BrowserFolder.create(named: "Talk", template: .deck, in: root, sources: storage)
        #expect(await folder.select(folder.selected, waitForIndex: true))
        let entry = try #require(folder.content?.entries.first { $0.media == .deck })
        await folder.inspect(entry)
        let original = try #require(folder.media)
        #expect(original == .deck(.starter))
        let before = try #require(folder.text)
        let slides = Deck(slides: [Slide(notes: "Speaker only")])
        let updated = try Deck.importingPowerPoint(slides.pptx()).deck
        await folder.editMedia(.deck(updated), original: original)
        let source = try #require(folder.text)
        #expect(try Deck(swiftSource: source) == slides)
        await folder.editMedia(.deck(Deck()), original: original)
        #expect(folder.text == source)
        await folder.undoContent()
        #expect(folder.text == before && folder.isRedo)
        await folder.undoContent()
        #expect(folder.text == source && folder.media == .deck(slides))
        let archive = try await BrowserPackage.archive(folder)
        #expect(try ProjectArchive.files(in: archive)[entry.path] == Data(source.utf8))
    }
}

@MainActor @Test func workshopUpdatesBothCoordinatesInOneBrowserUndoAndRoundTripsThePackage() async throws {
    try await withFolder { root, storage in
        let folder = try await BrowserFolder.create(named: "Workshop", template: .workshop, in: root, sources: storage)
        #expect(await folder.select(folder.selected, waitForIndex: true))
        let entries = try #require(folder.content?.entries)
        #expect(entries.map(\.editor) == ["Part Design", "Circuit Board"])
        let board = try #require(entries.first { $0.design == .circuit })
        await folder.inspect(board)
        let original = try #require(folder.design)
        let text = try #require(folder.text)
        let revision = folder.revision
        guard case .circuit(let model) = original.model else { Issue.record("Expected a board"); return }
        let moved = try #require(model.moving(.resistor, x: 28, y: 7))
        await folder.editDesign(.circuit(moved), from: original, revision: revision)
        let edited = try #require(folder.text)
        #expect(edited.contains("IndicatorBoard(r1X: 28, r1Y: 7)"))
        #expect(folder.canUndo && folder.design?.model == .circuit(moved))
        await folder.undoContent()
        #expect(folder.text == text && folder.isRedo)
        await folder.editDesign(.circuit(moved), from: original, revision: revision)
        #expect(folder.text == text && folder.contentError != nil && folder.isRedo)
        await folder.undoContent()
        #expect(folder.text == edited)
        let archive = try await BrowserPackage.archive(folder)
        #expect(try ProjectArchive.files(in: archive)[board.path] == Data(edited.utf8))
        await folder.inspect(board, showStudio: false)
        #expect(folder.design == nil && folder.site != nil)
        let plate = try #require(entries.first { $0.design == .fabrication })
        await folder.inspect(plate)
        let modelFile = try #require(folder.design)
        let files = Dictionary(uniqueKeysWithValues: modelFile.model.exports)
        #expect(Set(files.keys) == ["MountingPlate.stl", "MountingPlate.dxf"])
        #expect(try ProjectExport.zip(files) == modelFile.archive())
    }
}

@MainActor @Test func importedArchivesHaveSeparateStorageAndRoundTripAllIndexedFiles() async throws {
    try await withFolder { root, sources in
        let archive = try ProjectExport.zip(browserFiles)
        let package = try BrowserPackage(archive)
        #expect(package.title == "Tiny")
        let first = try await package.copy(in: root, sources: sources)
        let second = try await package.copy(in: root, sources: sources)
        #expect(first.id != second.id)
        let readme = try #require(first.paths.firstIndex(of: "README.md"))
        #expect(await first.select(readme))
        #expect(!first.canRunFile)
        #expect(try await BrowserPackage.archive(first) == archive)
        first.edit("My changes", slot: readme)
        _ = await first.retry()
        let edited = try await BrowserPackage.archive(first)
        #expect(try ProjectArchive.files(in: edited)["README.md"] == Data("My changes".utf8))
        #expect(await second.select(readme))
        #expect(try await BrowserPackage.archive(second) == archive)
    }
}

@MainActor @Test func starterRetainsEditsAndRespectsRemoval() async throws {
    try await withFolder { root, sources in
        var receipt = ""
        var fetches = 0
        @MainActor func install(_ restoring: Bool, _ current: BrowserFolder? = nil) async throws -> BrowserFolder? {
            try await BrowserPackage.install(in: root, sources: sources, reusing: current, restoring: restoring) {
                fetches += 1
                return try ProjectExport.zip(browserFiles)
            } resolve: { index, values, restore in
                if receipt == "removed", restore { receipt = "" }
                if !index.isEmpty {
                    let candidate = try JSONDecoder().decode(BrowserPackage.Receipt.self, from: Data(index.utf8))
                    try await sources.create(candidate.id, JSONDecoder().decode([String].self, from: Data(values.utf8)))
                    receipt = index
                }
                return receipt
            }
        }
        let first = try #require(try await install(false))
        #expect(await first.select(first.selected))
        #expect(first.product == "Larger")
        #expect(first.chooseProduct("Small"))
        let program = try await BrowserProgram(.product("Small"), in: first)
        #expect(program.targetFiles == ["Sources/Demo/App.swift", "Sources/Demo/Greeting.swift"])
        #expect(program.source.contains("import Isomer") && !program.source.contains("#Preview"))
        let slot = try #require(first.paths.firstIndex(of: "Sources/Demo/Greeting.swift"))
        #expect(await first.select(slot))
        first.edit("let greeting = \"Hi\"", slot: slot)
        _ = await first.retry()
        #expect(try await install(true, first) === first)
        let restored = try #require(try await install(false))
        #expect(await restored.select(restored.selected))
        #expect(restored.text == first.text)
        #expect(restored.product == "Small")
        #expect(fetches == 1)
        try await first.removeSources()
        receipt = "removed"
        #expect(try await install(false) == nil)
        #expect(fetches == 1)
        let fresh = try #require(try await install(true))
        #expect(fresh.id != first.id && fetches == 2)
    }
}

@Test func rejectCorruptOrLossyPackageImports() throws {
    var corrupted = try ProjectExport.zip(browserFiles)
    corrupted[40] ^= 1
    #expect(throws: BrowserPackage.Failure.self) { try BrowserPackage(corrupted) }
    var unsupported = browserFiles
    unsupported["DerivedData/Cache.bin"] = Data([0, 1])
    #expect(throws: BrowserPackage.Failure.self) { try BrowserPackage(ProjectExport.zip(unsupported)) }
}

@MainActor @Test func zipResourcesStayImmutableOutsideProductAndRoundTripByteForByte() async throws {
    try await withFolder { root, sources in
        var original = browserFiles
        let resource = "Sources/Demo/Resources/Picture.png"
        let binary = Data([0, 255, 1, 2, 3, 0, 128])
        original[resource] = binary
        original["Sources/Demo/Resources/empty"] = Data()
        original["Sources/Demo/Resources/readme.txt"] = Data("SwiftUI\n@main".utf8)
        let zip = try ProjectExport.zip(original)
        let folder = try await BrowserPackage(zip).copy(in: root, sources: sources)
        let slot = try #require(folder.paths.firstIndex(of: resource))
        #expect(await folder.select(slot))
        #expect(folder.isResource)
        #expect(!folder.canRunFile && !folder.canPreview)
        folder.edit("Unexpected write", slot: slot)
        #expect(folder.saved)
        #expect(try await BrowserPackage.archive(folder) == zip)
        #expect(folder.chooseProduct("Small"))
        let build = try await BrowserProgram(.product("Small"), in: folder)
        #expect(!build.source.contains(binary.base64EncodedString()))
        #expect(build.targetFiles == ["Sources/Demo/App.swift", "Sources/Demo/Greeting.swift"])
        let source = try #require(folder.paths.firstIndex(of: "Sources/Demo/Greeting.swift"))
        #expect(await folder.select(source))
        folder.edit("let greeting = \"Changed\"", slot: source)
        #expect(await folder.retry())
        let restored = try #require(BrowserFolder.restore(id: folder.id, in: root, sources: sources))
        #expect(await restored.select(restored.selected))
        let changed = try await BrowserPackage.archive(restored)
        original["Sources/Demo/Greeting.swift"] = Data("let greeting = \"Changed\"".utf8)
        #expect(try ProjectArchive.files(in: changed) == original)
    }
}

/// Prove that switching visual products uses the original package graph
/// for both Run and Preview. This stops before SDK compilation or execution.
@MainActor @Test func allInstalledProductsAndPreviewsStageFromTheBrowserCopy() async throws {
    let archive = try Data(contentsOf: URL(fileURLWithPath: "shared/app/Examples.zip"))
    try await withFolder { root, storage in
        let folder = try await BrowserPackage(archive).copy(in: root, sources: storage)
        #expect(await folder.select(folder.selected, waitForIndex: true))
        let package = try #require(folder.package)
        #expect(package.executables.count == 11)
        for product in package.products where product.kind == .executable {
            #expect(folder.chooseProduct(product.name))
            let slot = try #require(folder.productFile(product))
            #expect(await folder.select(slot, waitForIndex: true))
            #expect(folder.path.hasSuffix("/App.swift"))
            let members = Set(package.sourcePaths(for: product.name, in: folder.paths))
            let app = try await BrowserProgram(.product(product.name), in: folder)
            #expect(app.commandMain == nil)
            #expect(Set(app.targetFiles) == members)
            let preview = try await BrowserProgram(.preview(0), in: folder)
            #expect(Set(preview.targetFiles) == members)
            #expect(preview.source != app.source)
            try await preview.validate(in: folder)
        }
        let exported = try await BrowserPackage.archive(folder)
        #expect(try ProjectArchive.files(in: exported) == ProjectArchive.files(in: archive))
    }
}
