import Foundation
import ShakerWorkspace
import Testing

private func workspace(_ test: (URL) throws -> Void) throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: base) }
    try test(base)
}

@Test func openingFileMatchesFirstProductEvenWhenItSortsLast() throws {
    try workspace { base in
        let root = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Examples", products: [
                .executable(name: "Slalom", targets: ["Slalom"]),
                .executable(name: "ReadingRoom", targets: ["ReadingRoom"])
            ], targets: [.executableTarget(name: "Slalom"), .executableTarget(name: "ReadingRoom")])
            """,
            "Sources/ReadingRoom/ReadingRoomApp.swift": "struct ReadingRoomApp {}",
            "Sources/Slalom/Course.swift": "struct Course {}",
            "Sources/Slalom/SlalomApp.swift": "struct SlalomApp {}"
        ], at: base.appendingPathComponent("Examples"))
        let package = try #require(try SwiftPackageFolder(opening: root))
        let first = try #require(package.summary?.preferredProduct(""))
        #expect(first == "Slalom")
        #expect(package.openingSource(for: first) == "Sources/Slalom/SlalomApp.swift")
        #expect(package.openingSource(for: "ReadingRoom") == "Sources/ReadingRoom/ReadingRoomApp.swift")
        #expect(package.openingSource(for: first, restoring: "Sources/Slalom/Course.swift") == "Sources/Slalom/Course.swift")
        #expect(package.openingSource(for: first, restoring: "Removed.swift") == "Sources/Slalom/SlalomApp.swift")
        #expect(package.openingSource(for: "") == "Package.swift")
    }
}

@Test func aVisualEntryOpensOnceAndNeverReplacesAnExplicitFile() throws {
    try workspace { base in
        let entry = "Sources/Viewer/Showcase.swift"
        let helper = "Sources/Viewer/App.swift"
        let library = "Sources/Shared/App.swift"
        let root = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Lab", products: [
                .executable(name: "Clock", targets: ["Viewer"])
            ], targets: [.target(name: "Shared"), .executableTarget(name: "Viewer", dependencies: ["Shared"])])
            """,
            library: "#Preview { Face() }",
            helper: "// @main struct App {}\nlet example = \"@main #Editor\"",
            "Sources/Viewer/Clock.swift": "struct Clock {}",
            entry: "import SwiftUI\n@main struct ClockApp: App {}\n#Editor(\"Clock\") { Clock() }"
        ], at: base.appendingPathComponent("Lab"))
        let folder = try #require(try SwiftPackageFolder(opening: root))
        #expect(folder.openingSource(for: "Clock") == entry)
        for path in [helper, library, "Sources/Viewer/Clock.swift", "Package.swift"] {
            #expect(folder.openingSource(for: "Clock", restoring: path) == path)
        }
    }
}

@Test func executableBuildUsesOnlySelectedSourcesAndRechecksMembership() throws {
    try workspace { base in
        let root = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Viewer", products: [
                .library(name: "Utilities", targets: ["Library"]),
                .executable(name: "Reader", targets: ["App"]),
                .executable(name: "Writer", targets: ["Other"])
            ], targets: [.target(name: "Library"), .executableTarget(name: "App"), .executableTarget(name: "Other")])
            """,
            "Sources/App/Reader.swift": "import SwiftUI\n@main struct Reader: App {}",
            "Sources/App/Views/Screen.swift": "struct Screen {}",
            "Sources/Library/Text.swift": "struct NotHere {}",
            "Sources/Other/Writer.swift": "struct Writer {}"
        ], at: base.appendingPathComponent("Reader"))
        let package = try #require(try SwiftPackageFolder(opening: root))
        let summary = try #require(package.summary)
        #expect(summary.preferredProduct("") == "Utilities")
        #expect(summary.preferredProduct("Missing") == "Utilities")
        #expect(summary.preferredProduct("Writer") == "Writer")
        #expect(throws: ProjectProgram.Issue.library) {
            try ProjectProgram(package: package, product: "Utilities", file: nil)
        }
        let selection = try package.open("Sources/Other/Writer.swift")
        let program = try ProjectProgram(package: package, product: "Reader", file: selection)
        #expect(program.sources.keys.sorted() == ["Sources/App/Reader.swift", "Sources/App/Views/Screen.swift"])
        try program.validate()
        try Data("updated".utf8).write(to: selection.file)
        try program.validate()
        try Data("late".utf8).write(to: root.appendingPathComponent("Sources/App/New.swift"))
        #expect(throws: ProjectProgram.Issue.changed) { try program.validate() }
        let refreshed = try package.refreshed()
        let rebuilt = try ProjectProgram(package: refreshed, product: "Reader", file: nil)
        try Data("changed".utf8).write(to: root.appendingPathComponent("Sources/App/New.swift"))
        #expect(throws: ProjectProgram.Issue.changed) { try rebuilt.validate() }
    }
}

@Test func previewUsesOnlyTheOpenFilesTargetAndKeepsTheRunProduct() throws {
    try workspace { base in
        let app = "Sources/Card/App.swift"
        let view = "Sources/Card/Greeting.swift"
        let other = "Sources/Elsewhere/App.swift"
        let root = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Many", products: [
                .executable(name: "Reader", targets: ["Elsewhere"]),
                .executable(name: "Writer", targets: ["Card"])
            ], targets: [.executableTarget(name: "Elsewhere"),
                         .executableTarget(name: "Card", exclude: ["Excluded.swift"])])
            """,
            app: ProjectPreviewFixture.entry,
            view: ProjectPreviewFixture.companion + """

            #Preview("Evening") { GreetingCard(message: "Second Evening") }
            """,
            "Sources/Card/Excluded.swift": "#Preview {",
            other: "import SwiftUI\n@main struct Other: App {}"
        ], at: base.appendingPathComponent("Many"))
        let package = try #require(try SwiftPackageFolder(opening: root))
        let summary = try #require(package.summary)
        let run = summary.preferredProduct("Reader")
        let file = try package.open(view)
        let preview = try ProjectProgram(package: package, previewing: view, file: file)
        #expect(preview.sources.keys.sorted() == [app, view])
        let sources = try preview.previewSources(index: 1)
        let selected = try #require(sources[view])
        let companion = try #require(sources[app])
        #expect(selected.contains("Second Evening"))
        #expect(!selected.contains("Evening in the preview"))
        #expect(selected.components(separatedBy: "@main").count == 2)
        #expect(!companion.contains("@main") && companion.contains("enum Greeting"))
        #expect(!companion.contains("Morning in the preview"))
        #expect(!companion.contains("Morning in the app"))
        #expect(throws: (any Error).self) { try preview.previewSources(index: 2) }
        let product = try ProjectProgram(package: package, product: run, file: file)
        #expect(product.product == "Reader" && product.sources.keys.sorted() == [other])
        #expect(throws: ProjectProgram.Issue.changed) {
            try ProjectProgram(package: package, previewing: app, file: file)
        }

        let helper = try package.open(app).file
        let unrelated = try package.open(other).file
        var marks = PreviewReview(paths: [helper.path, unrelated.path])
        let request = marks.scoped(to: package, previewing: view, file: file.file)
        #expect(request.paths == [helper.path])
        let inputs = preview.sources.keys.map { package.root.appendingPathComponent($0) }
        #expect(marks.approving(PreviewReview(), compiled: inputs) == nil)
        #expect(marks.approving(request, compiled: inputs)?.paths == [unrelated.path])
        marks.set(helper, required: true)
        #expect(marks.approving(request, compiled: inputs) == nil)
        try Data("#Preview {".utf8).write(to: helper)
        #expect(throws: ProjectProgram.Issue.changed) { try preview.validate() }
        let edited = try ProjectProgram(package: package, previewing: view, file: file)
        #expect(throws: (any Error).self) { try edited.previewSources(index: 0) }
        try product.validate()
    }
}

@Test func previewInSharedLibraryResolvesItsOwnModuleAndValidatesNewCompanions() throws {
    try workspace { base in
        let view = "Widgets/Views/Props.swift"
        let root = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Many", targets: [
                .target(name: "Shared", path: "Widgets", sources: ["Views"]),
                .executableTarget(name: "A", dependencies: ["Shared"]),
                .executableTarget(name: "B", dependencies: ["Shared"])
            ])
            """,
            view: "import SwiftUI\n#Preview { Text(message) }",
            "Widgets/Views/Message.swift": "let message = \"Shared\"",
            "Widgets/NotSource.swift": "#Preview {",
            "Sources/A/App.swift": "@main struct A: App {}",
            "Sources/B/App.swift": "@main struct B: App {}"
        ], at: base.appendingPathComponent("Many"))
        let package = try #require(try SwiftPackageFolder(opening: root))
        let file = try package.open(view)
        let preview = try ProjectProgram(package: package, previewing: view, file: file)
        #expect(preview.product == "Shared")
        #expect(preview.sources.keys.sorted() == ["Widgets/Views/Message.swift", view])
        #expect(try preview.previewSources(index: 0)[view]?.contains("Text(message)") == true)
        let outside = "Widgets/NotSource.swift"
        #expect(throws: ProjectProgram.Issue.previewTarget) {
            try ProjectProgram(package: package, previewing: outside, file: package.open(outside))
        }
        try preview.validate()
        try Data("let x = 0".utf8).write(to: root.appendingPathComponent("Widgets/Views/Late.swift"))
        #expect(throws: ProjectProgram.Issue.changed) { try preview.validate() }
    }
}

@Test func previewsStageLocalLibrariesOnceAndReviewTheirTransitiveInputs() throws {
    try workspace { base in
        let root = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Gallery", targets: [
                .target(name: "Words"),
                .target(name: "Cards", dependencies: ["Words"]),
                .executableTarget(name: "Gallery", dependencies: ["Cards", "Words"]),
                .executableTarget(name: "Notebook", dependencies: ["Cards"])
            ])
            """,
            "Sources/Words/Name.swift": "public let label = \"Evening\"",
            "Sources/Cards/Name.swift": "import Words\npublic let caption = label\n#Preview { Text(\"Inactive\") }",
            "Sources/Gallery/App.swift": "import Cards\nimport SwiftUI\n#Preview { Text(caption) }",
            "Sources/Notebook/Other.swift": "#Preview {"
        ], at: base.appendingPathComponent("Gallery"))
        let folder = try #require(try SwiftPackageFolder(opening: root))
        let path = "Sources/Gallery/App.swift"
        let file = try folder.open(path)
        let program = try ProjectProgram(package: folder, previewing: path, file: file)
        #expect(program.libraries.map(\.name) == ["Words", "Cards"])
        #expect(program.libraries.flatMap(\.sources) == ["Sources/Words/Name.swift", "Sources/Cards/Name.swift"])
        let sources = try program.previewSources(index: 0)
        #expect(sources.count == 3)
        #expect(sources["Sources/Cards/Name.swift"]?.contains("Inactive") == false)
        let dependency = try folder.open("Sources/Words/Name.swift").file
        let unrelated = try folder.open("Sources/Notebook/Other.swift").file
        let pending = PreviewReview(paths: [dependency.path, unrelated.path])
        let request = pending.scoped(to: folder, previewing: path, file: file.file)
        #expect(request.paths == [dependency.path])
        let compiled = sources.keys.map { folder.root.appendingPathComponent($0) }
        #expect(pending.approving(PreviewReview(), compiled: compiled) == nil)
        #expect(pending.approving(request, compiled: compiled)?.paths == [unrelated.path])
        try Data("public let label = \"Midnight\"".utf8).write(to: dependency)
        #expect(throws: ProjectProgram.Issue.changed) { try program.validate() }
    }
}

@Test func toolkitPreviewChecksDeclaredResourcesAndReviewBeforeStarting() throws {
    try workspace { base in
        let root = try ProjectTemplate.toolkit.create(at: base.appendingPathComponent("Kit.shaker"))
        let package = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        let path = "Sources/MyApp/App.swift"
        let resource = "Resources/ProjectLibrary/Message.txt"
        let file = try package.open(path)
        let program = try ProjectProgram(package: package, previewing: path, file: file)
        #expect(program.inputPaths.sorted() == [resource, path, "Sources/ProjectLibrary/Greeting.swift"])
        #expect(program.resourceAccessors.count == 1)
        let accessor = try #require(program.resourceAccessors["ProjectLibrary"])
        #expect(accessor.contains(Data("ProjectLibrary/Message.txt".utf8).base64EncodedString()))
        #expect(accessor.contains(Data("Hello".utf8).base64EncodedString()))
        #expect(!accessor.contains(root.path))
        let message = root.appendingPathComponent(resource)
        let marks = PreviewReview(paths: [message.path])
        #expect(marks.scoped(to: package, previewing: path, file: file.file) == marks)
        #expect(marks.approving(PreviewReview(), compiled: program.inputPaths.map(root.appendingPathComponent)) == nil)
        try program.validate()
        try Data("Changed".utf8).write(to: message)
        #expect(throws: ProjectProgram.Issue.changed) { try program.validate() }
        try Data(count: 2 * 1_024 * 1_024 + 1).write(to: message)
        #expect(throws: ProjectProgram.Issue.tooLarge) {
            try ProjectProgram(package: package, previewing: path, file: file)
        }
        try FileManager.default.removeItem(at: message)
        try FileManager.default.createSymbolicLink(at: message, withDestinationURL: file.file)
        #expect(throws: (any Error).self) { try program.validate() }
    }
}

@Test func automaticPreviewOnlyAcceptsEditsToTheReviewedSource() throws {
    try workspace { base in
        let root = try ProjectTemplate.toolkit.create(at: base.appendingPathComponent("Kit.shaker"))
        let path = "Sources/MyApp/App.swift"
        func snapshot() throws -> ProjectProgram {
            let folder = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
            return try ProjectProgram(package: folder, previewing: path, file: folder.open(path))
        }
        let displayed = try snapshot()
        let view = root.appendingPathComponent(path)
        let edit = try String(contentsOf: view, encoding: .utf8) + "\n// In the active editor"
        try Data(edit.utf8).write(to: view)
        // The displayed snapshot is stale, but the editor may rebuild a
        // new one if only the reviewed file changed.
        #expect(throws: ProjectProgram.Issue.changed) { try displayed.validate() }
        let updated = try snapshot()
        #expect(displayed.permitsAutomaticPreview(of: updated))
        for companion in ["Sources/ProjectLibrary/Greeting.swift", "Resources/ProjectLibrary/Message.txt", "Package.swift"] {
            let url = root.appendingPathComponent(companion)
            let original = try Data(contentsOf: url)
            try (original + Data("\n".utf8)).write(to: url)
            let changed = try snapshot()
            #expect(!updated.permitsAutomaticPreview(of: changed))
            #expect(throws: ProjectProgram.Issue.changed) { try updated.validate() }
            try original.write(to: url)
        }
        try updated.validate()
        try Data("struct New {}".utf8).write(to: root.appendingPathComponent("Sources/ProjectLibrary/New.swift"))
        let expanded = try snapshot()
        #expect(!updated.permitsAutomaticPreview(of: expanded))
    }
}

@Test func previewRejectsCollidingProcessedFilesAndEscapesNames() throws {
    try workspace { base in
        let path = "Sources/Art/Art.swift"
        let root = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Art", targets: [.target(name: "Art", resources: [.process("Inputs")])])
            """,
            path: "import SwiftUI\n#Preview { Text(\"Art\") }"
        ], at: base.appendingPathComponent("Art"))
        let inputs = root.appendingPathComponent("Sources/Art/Inputs")
        let leaf = "image\".txt"
        let original = inputs.appendingPathComponent("One").appendingPathComponent(leaf)
        try FileManager.default.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("input".utf8).write(to: original)
        let package = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        let file = try package.open(path)
        let program = try ProjectProgram(package: package, previewing: path, file: file)
        let code = try #require(program.resourceAccessors["Art"])
        #expect(!code.contains(leaf) && code.contains(Data(leaf.utf8).base64EncodedString()))
        try Data("collision".utf8).write(to: inputs.appendingPathComponent(leaf))
        #expect(throws: ProjectProgram.Issue.resources) { try program.validate() }
    }
}

@Test func noProductOrMissingPinDoesNotSilentlyRunABuiltIn() throws {
    try workspace { base in
        let manifest = """
        import PackageDescription
        let package = Package(name: "Quiet", targets: [.target(name: "Quiet")])
        """
        let root = try ExampleLibrary.create(["Package.swift": manifest, "Sources/Quiet/Empty.swift": ""],
                                              at: base.appendingPathComponent("Quiet"))
        let package = try #require(try SwiftPackageFolder(opening: root))
        #expect(package.summary?.preferredProduct("Sketch") == "")
        #expect(throws: ProjectProgram.Issue.unavailable) {
            try ProjectProgram(package: package, product: "Sketch", file: nil)
        }
        let app = try StarterApp.create(named: "App", in: base)
        let url = app.appendingPathComponent("Package.swift")
        let changed = try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: BundledShaker.shakerVersion, with: "99.99.99")
        try Data(changed.utf8).write(to: url)
        let opened = try #require(try SwiftPackageFolder(opening: app))
        #expect(throws: ProjectProgram.Issue.unsupportedDependency) {
            try ProjectProgram(package: opened, product: "MyApp", file: nil)
        }
    }
}

@Test func resourcesAndCompilerDirectivesAreNotSilentlyIgnored() throws {
    try workspace { base in
        let root = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Game", targets: [
                .executableTarget(name: "App", resources: [.process("Assets")])
            ])
            """,
            "Sources/App/main.swift": "@main struct Main { static func main() {} }"
        ], at: base.appendingPathComponent("Game"))
        let folder = try #require(try SwiftPackageFolder(opening: root))
        #expect(throws: ProjectProgram.Issue.resources) {
            try ProjectProgram(package: folder, product: "App", file: nil)
        }
        for text in ["#embed(\"file\")", "#externalMacro(module: \"External\")", "let source = #filePath"] {
            do {
                try ProjectExportInput.validateWasmSource(text)
                Issue.record("An unsupported directive reached the compiler.")
            } catch ProjectExportError.unsupportedWebSource {}
        }
    }
}

@Test func eachSourceCanSupplyThePreviewInATwoFileProgram() throws {
    try workspace { base in
        let main = "Sources/App/main.swift", card = "Sources/App/GreetingCard.swift"
        let root = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Greeting", targets: [.executableTarget(name: "App")])
            """,
            main: ProjectPreviewFixture.entry,
            card: ProjectPreviewFixture.companion,
        ], at: base.appendingPathComponent("Greeting"))
        let package = try #require(try SwiftPackageFolder(opening: root))
        let program = try ProjectProgram(package: package, product: "App", file: package.open(card))
        let files = program.sources.mapValues { String(decoding: $0, as: UTF8.self) }
        let app = try files.values.map(ProjectPreview.application).joined(separator: "\n")
        #expect(app.contains("Morning in the app"))
        #expect(!app.contains("#Preview"))
        #expect(!app.contains("in the preview"))
        for (selected, other, name) in [(main, card, "Morning"), (card, main, "Evening")] {
            let selectedSource = try #require(files[selected])
            let companion = try #require(files[other])
            let choice = try #require(try ProjectPreview.previews(selectedSource).first)
            #expect(choice.name == name)
            let prepared = try choice.source + "\n" + ProjectPreview.declarations(companion)
            #expect(prepared.contains("\(name) in the preview"))
            #expect(prepared.components(separatedBy: "in the preview").count == 2)
            #expect(!prepared.contains("Morning in the app"))
            #expect(!prepared.contains("#Preview"))
            #expect(prepared.components(separatedBy: "@main").count == 2)
            #expect(prepared.contains("enum Greeting {") && prepared.contains("struct GreetingCard: View"))
        }
        try program.validate()
    }
}

@Test func runUsesExactSavedBytesEvenForNamesMatchingOldBundledPrograms() throws {
    try workspace { base in
        let course = "Sources/Slalom/Course.swift"
        let scene = "Sources/ReadingRoom/Scene.swift"
        let catalog = [
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Examples", products: [
                .executable(name: "Slalom", targets: ["Slalom"]),
                .executable(name: "ReadingRoom", targets: ["ReadingRoom"]),
            ], dependencies: [
                .package(url: "\(BundledShaker.shakerURL)", exact: "\(BundledShaker.shakerVersion)")
            ], targets: [
                .executableTarget(name: "Slalom"), .executableTarget(name: "ReadingRoom"),
            ])
            """,
            "Sources/Slalom/SlalomApp.swift": "struct SlalomApp {}",
            "Sources/Slalom/SlalomScene.swift": "struct SlalomScene {}",
            course: "// café",
            "Sources/ReadingRoom/ReadingRoomApp.swift": "struct ReadingRoomApp {}",
            "Sources/ReadingRoom/ReadingRoomView.swift": "struct ReadingRoomView {}",
            scene: "let weight = 2",
        ]
        let root = try ExampleLibrary.create(catalog, at: base.appendingPathComponent("Examples"))
        func stage(_ name: String) throws -> ProjectProgram {
            let folder = try #require(try SwiftPackageFolder(opening: root))
            let program = try ProjectProgram(package: folder, product: name, file: nil)
            return program
        }
        let first = try stage("Slalom")
        let other = try stage("ReadingRoom")
        #expect(first.sources[course] == Data("// café".utf8))
        #expect(first.sources[scene] == nil)
        // Swift considers these equivalent, but source revisions are bytes.
        let next = Data("// cafe\u{301}".utf8)
        try next.write(to: root.appendingPathComponent(course))
        #expect(throws: ProjectProgram.Issue.changed) { try first.validate() }
        try other.validate()
        #expect(try stage("Slalom").sources[course] == next)
        try Data("let weight = 4".utf8).write(to: root.appendingPathComponent(scene))
        #expect(throws: ProjectProgram.Issue.changed) { try other.validate() }
        #expect(try stage("ReadingRoom").sources[scene] == Data("let weight = 4".utf8))
    }
}

@Test func runAndPreviewReadTheSameGraphAndHonorAnExecutableProductAlias() throws {
    try workspace { base in
        let app = "Sources/Viewer/App.swift"
        let asset = "Sources/Viewer/Title.txt"
        let shared = "Sources/Shared/Logic.swift"
        let other = "Sources/Other/App.swift"
        let catalog = [
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Suite", products: [
                .executable(name: "Gallery", targets: ["Viewer"]),
                .executable(name: "Extra", targets: ["Other"]),
            ], dependencies: [
                .package(url: "\(BundledShaker.shakerURL)", exact: "\(BundledShaker.shakerVersion)")
            ], targets: [
                .target(name: "Shared", dependencies: [.product(name: "ShakerGeometry", package: "shaker")]),
                .executableTarget(name: "Viewer", dependencies: ["Shared"], resources: [.copy("Title.txt")]),
                .executableTarget(name: "Other", dependencies: [.product(name: "Unlisted", package: "shaker")]),
            ])
            """,
            app: "import Shared\nimport SwiftUI\n#Preview { Text(\"Hello\") }",
            shared: "import ShakerGeometry\npublic struct Logic {}",
            other: "struct Other {}",
        ]
        let root = try ExampleLibrary.create(catalog, at: base.appendingPathComponent("Suite"))
        try Data("Title".utf8).write(to: root.appendingPathComponent(asset))
        let folder = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        let run = try ProjectProgram(package: folder, product: "Gallery", file: nil)
        let preview = try ProjectProgram(package: folder, previewing: app, file: folder.open(app))
        #expect(run.product == "Gallery")
        #expect(run.entryModule == "Viewer")
        #expect(run.entryModule == preview.entryModule)
        #expect(run.inputPaths == preview.inputPaths)
        #expect(run.libraries.map(\.name) == ["Shared"])
        #expect(run.libraries == preview.libraries)
        #expect(run.sources == preview.sources)
        #expect(!preview.permitsAutomaticPreview(of: run))
        #expect(!run.permitsAutomaticPreview(of: preview))
        #expect(run.resourceAccessors == preview.resourceAccessors)
        #expect(run.resourceAccessors["Viewer"]?.contains(Data("Title".utf8).base64EncodedString()) == true)
        #expect(!run.inputPaths.contains(other))
        #expect(throws: ProjectProgram.Issue.unsupportedDependency) {
            try ProjectProgram(package: folder, product: "Extra", file: nil)
        }
        try Data("struct Unrelated {}".utf8).write(to: root.appendingPathComponent(other))
        try preview.validate()
        let unchanged = try ProjectProgram(package: folder, previewing: app, file: folder.open(app))
        #expect(preview.permitsAutomaticPreview(of: unchanged))
        try Data("Another".utf8).write(to: root.appendingPathComponent(asset))
        #expect(throws: ProjectProgram.Issue.changed) { try run.validate() }
        #expect(throws: ProjectProgram.Issue.changed) { try preview.validate() }
    }
}

@Test func sharingReadsTheSavedManifestAndCompanionsAndRefusesDraftsOrStaleSource() throws {
    try workspace { base in
        let canvas = "Sources/Sketch/Canvas.swift"
        let files = [
            "Package.swift": "import PackageDescription\nlet package = Package(name: \"Sketch\")",
            canvas: "// canvas", "Sources/Sketch/Other.swift": "// other",
        ]
        let root = try ExampleLibrary.create(files, at: base.appendingPathComponent("Sketch"))
        var package = try #require(try SwiftPackageFolder(opening: root))
        let editor = try package.open(canvas)
        func snapshot() throws -> [String: Data] {
            try ProjectExport.savedSwiftSources(in: package, editor: editor, text: "// canvas")
        }
        #expect(try snapshot() == files.mapValues { Data($0.utf8) })
        try Data("// added".utf8).write(to: root.appendingPathComponent("Extra.swift"))
        #expect(try snapshot()["Extra.swift"] == Data("// added".utf8))
        try Data("// external".utf8).write(to: editor.file)
        #expect(throws: ProjectProgram.Issue.changed) { try snapshot() }
        try editor.original.write(to: editor.file)
        var other = try package.open("Sources/Sketch/Other.swift")
        other.draft = Data("// draft".utf8)
        try package.storeDraft(other, at: "Sources/Sketch/Other.swift")
        #expect(throws: ProjectProgram.Issue.changed) { try snapshot() }
    }
}

@Test func libraryBuildIsSeparateFromRunAndScopesInputs() throws {
    try workspace { base in
        let root = try ProjectTemplate.toolkit.create(at: base.appendingPathComponent("Kit.shaker"))
        let package = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        let product = "ProjectLibrary"
        let resource = "Resources/ProjectLibrary/Message.txt"
        let source = "Sources/ProjectLibrary/Greeting.swift"
        let program = try ProjectProgram(package: package, building: product)
        #expect(program.isLibrary)
        #expect(program.libraries.isEmpty)
        #expect(program.entryModule == product)
        #expect(program.inputPaths.sorted() == [resource, source])
        #expect(program.resourceAccessors.keys.sorted() == [product])
        #expect(throws: ProjectProgram.Issue.library) { try ProjectProgram(package: package, product: product, file: nil) }
        #expect(throws: ProjectProgram.Issue.unavailable) { try ProjectProgram(package: package, building: "MyCLI") }
        try Data("not part of this build".utf8).write(to: root.appendingPathComponent("Sources/MyApp/App.swift"))
        try program.validate()
        try Data("Changed message".utf8).write(to: root.appendingPathComponent(resource))
        #expect(throws: ProjectProgram.Issue.changed) { try program.validate() }
    }
}

@Test func oneLibraryProductMayPublishSeveralOverlappingTargets() throws {
    try workspace { base in
        let root = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Artwork", products: [
                .library(name: "Layers", targets: ["Shapes", "Colors", "Common"]),
                .executable(name: "Viewer", targets: ["App"])
            ], targets: [
                .target(name: "Common"),
                .target(name: "Shapes", dependencies: ["Common"]),
                .target(name: "Colors", dependencies: ["Common"]),
                .executableTarget(name: "App", dependencies: ["Shapes", "Colors"])
            ])
            """,
            "Sources/Common/Common.swift": "public struct Common {}",
            "Sources/Colors/Colors.swift": "import Common\npublic struct Colors {}",
            "Sources/Shapes/Shapes.swift": "import Common\npublic struct Shapes {}",
            "Sources/App/main.swift": "print(1)"
        ], at: base.appendingPathComponent("Artwork"))
        let package = try #require(try SwiftPackageFolder(opening: root))
        let program = try ProjectProgram(package: package, building: "Layers")
        let modules = program.libraries.map(\.name) + [program.entryModule]
        #expect(modules.count == 3)
        #expect(modules.first == "Common")
        #expect(modules.sorted() == ["Colors", "Common", "Shapes"])
        #expect(program.inputPaths.count == 3)
        #expect(program.sources["Sources/App/main.swift"] == nil)
        try program.validate()
        try Data("struct Ink {}".utf8).write(to: root.appendingPathComponent("Sources/Colors/Ink.swift"))
        #expect(throws: ProjectProgram.Issue.changed) { try program.validate() }
    }
}

@Test func toolkitBuildAndRunSelectThreeDifferentOutputs() throws {
    try workspace { base in
        let root = try ProjectTemplate.toolkit.create(at: base.appendingPathComponent("Kit.shaker"))
        let package = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        let library = try ProjectProgram(package: package, building: "ProjectLibrary")
        let app = try ProjectProgram(package: package, product: "MyApp", file: nil)
        let command = try ProjectProgram(package: package, product: "MyCLI", file: nil)
        #expect(try library.output() == .library)
        #expect(try app.output() == .application)
        #expect(try command.output() == .command(main: "Sources/MyCLI/main.swift"))
        let data = try #require(command.commandResources.first)
        #expect(data == ["ProjectLibrary/Message.txt": Data("Hello".utf8)])
        let accessor = try #require(command.commandAccessors["ProjectLibrary"])
        #expect(accessor.contains("/tmp/shaker-bundle-0"))
        #expect(!accessor.contains(Data("Hello".utf8).base64EncodedString()))
        #expect(!accessor.contains(root.path))
    }
}

@Test func launchUsesTheMainDeclarationAndOnlyTheExecutableTarget() throws {
    #expect(ProjectPreview.entry(in: "@main public struct Show: SwiftUI.App {}") == .app)
    #expect(ProjectPreview.entry(in: "import SwiftUI\n@main enum Console { static func main() {} }") == .command)
    #expect(ProjectPreview.entry(in: "let code = \"@main struct False: App {}\"") == .none)
    #expect(ProjectPreview.entry(in: "/* @main struct False: App {} */") == .none)
    try workspace { base in
        let root = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "CLI", targets: [
                .target(name: "Kit"),
                .executableTarget(name: "CLI", dependencies: ["Kit"])
            ])
            """,
            "Sources/Kit/Widget.swift": "import SwiftUI\n@main struct Widget: App {}",
            "Sources/CLI/Console.swift": "print(1)"
        ], at: base.appendingPathComponent("CLI"))
        func output() throws -> ProjectProgram.Output {
            let package = try #require(try SwiftPackageFolder(opening: root))
            return try ProjectProgram(package: package, product: "CLI", file: nil).output()
        }
        #expect(try output() == .command(main: "Sources/CLI/Console.swift"))
        let companion = root.appendingPathComponent("Sources/CLI/Other.swift")
        try Data("struct Other {}".utf8).write(to: companion)
        #expect(throws: ProjectProgram.Issue.commandTarget) { try output() }
        let entry = root.appendingPathComponent("Sources/CLI/Console.swift")
        try Data("import SwiftUI\n@main struct CLI { static func main() {} }".utf8).write(to: entry)
        #expect(try output() == .command(main: nil))
    }
}
