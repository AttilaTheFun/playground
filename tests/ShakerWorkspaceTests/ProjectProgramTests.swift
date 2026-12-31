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
        #expect(program.example == nil)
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

@Test func noProductOrMissingPinDoesNotSilentlyRunABuiltIn() throws {
    try workspace { base in
        let manifest = """
        import PackageDescription
        let package = Package(name: "Quiet", targets: [.target(name: "Quiet")])
        """
        let root = try ExampleLibrary.create(["Package.swift": manifest, "Sources/Quiet/Empty.swift": ""],
                                              at: base.appendingPathComponent("Quiet"))
        let package = try #require(try SwiftPackageFolder(opening: root))
        #expect(package.summary?.preferredProduct("Orbit") == "")
        #expect(throws: ProjectProgram.Issue.unavailable) {
            try ProjectProgram(package: package, product: "Orbit", file: nil)
        }
        let app = try StarterApp.create(named: "App", in: base)
        let url = app.appendingPathComponent("Package.swift")
        let changed = try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: OrbitExample.shakerVersion, with: "99.99.99")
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

@Test func builtInRunComparesSourceBytesAndOnlyIgnoresAnActiveGravityHook() throws {
    try workspace { base in
        let course = "Sources/Slalom/Course.swift"
        let scene = "Sources/ReadingRoom/Scene.swift"
        let gravity = "Orbit/Abilities/Gravity.swift"
        let orbit = "Orbit/SolarSystem.swift"
        let catalog = [
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Examples", products: [
                .executable(name: "Slalom", targets: ["Slalom"]),
                .executable(name: "ReadingRoom", targets: ["ReadingRoom"]),
                .executable(name: "Orbit", targets: ["Orbit"])
            ], dependencies: [
                .package(url: "\(OrbitExample.shakerURL)", exact: "\(OrbitExample.shakerVersion)")
            ], targets: [
                .executableTarget(name: "Slalom"), .executableTarget(name: "ReadingRoom"),
                .executableTarget(name: "Orbit", path: "Orbit")
            ])
            """,
            "Sources/Slalom/SlalomApp.swift": "struct SlalomApp {}",
            "Sources/Slalom/SlalomScene.swift": "struct SlalomScene {}",
            course: "// café",
            "Sources/ReadingRoom/ReadingRoomApp.swift": "struct ReadingRoomApp {}",
            "Sources/ReadingRoom/ReadingRoomView.swift": "struct ReadingRoomView {}",
            scene: "let weight = 2",
            "Orbit/OrbitApp.swift": "struct OrbitApp {}",
            gravity: "let gravity = 1", orbit: "let worlds = 6",
            "Orbit/Music/Score.swift": "let bpm = 123"
        ]
        let root = try ExampleLibrary.create(catalog, at: base.appendingPathComponent("Examples"))
        func stage(_ name: String) throws -> ProjectProgram {
            let folder = try #require(try SwiftPackageFolder(opening: root))
            let program = try ProjectProgram(package: folder, product: name, file: nil)
            #expect(program.example?.rawValue == name)
            return program
        }
        for name in ["Slalom", "ReadingRoom", "Orbit"] {
            let stock = try stage(name)
            #expect(stock.exampleEdits(comparedTo: catalog, liveGravity: false) == nil)
        }
        let preview = try stage("Slalom").exampleEdits(comparedTo: catalog, liveGravity: false,
                                                        draft: (course, "// new speed"))
        #expect(preview?.paths == [course])
        #expect(preview?.canBuild == true)
        #expect(preview?.notice.contains("Course.swift") == true)
        // Canonically equivalent Swift strings can contain different bytes.
        try Data("// cafe\u{301}".utf8).write(to: root.appendingPathComponent(course))
        #expect(try stage("Slalom").exampleEdits(comparedTo: catalog, liveGravity: false)?.paths == [course])
        #expect(try stage("ReadingRoom").exampleEdits(comparedTo: catalog, liveGravity: false) == nil)
        try Data("let weight = 4".utf8).write(to: root.appendingPathComponent(scene))
        let room = try #require(try stage("ReadingRoom").exampleEdits(comparedTo: catalog, liveGravity: false))
        #expect(room.paths == [scene])
        #expect(!room.canBuild && room.notice.contains("Scene.swift") && room.notice.contains("SwiftPM"))
        try Data("let gravity = 2".utf8).write(to: root.appendingPathComponent(gravity))
        let live = try stage("Orbit")
        #expect(live.exampleEdits(comparedTo: catalog, liveGravity: true) == nil)
        #expect(live.exampleEdits(comparedTo: catalog, liveGravity: false)?.paths == [gravity])
        try Data("let worlds = 8".utf8).write(to: root.appendingPathComponent(orbit))
        let structural = try #require(try stage("Orbit").exampleEdits(comparedTo: catalog, liveGravity: true))
        #expect(structural.paths == [orbit])
        #expect(!structural.canBuild && structural.notice.contains("SolarSystem.swift"))
        try FileManager.default.removeItem(at: root.appendingPathComponent("Orbit/Music/Score.swift"))
        try Data("// new".utf8).write(to: root.appendingPathComponent("Orbit/Extra.swift"))
        #expect(try stage("Orbit").exampleEdits(comparedTo: catalog, liveGravity: true)?.paths ==
                ["Orbit/Extra.swift", "Orbit/Music/Score.swift", orbit])
    }
}

@Test func sharingReadsTheSavedManifestAndCompanionsAndRefusesDraftsOrStaleSource() throws {
    try workspace { base in
        let gravity = "Sources/Orbit/Gravity.swift"
        let files = [
            "Package.swift": "import PackageDescription\nlet package = Package(name: \"Orbit\")",
            gravity: "// gravity", "Sources/Orbit/Other.swift": "// other",
        ]
        let root = try ExampleLibrary.create(files, at: base.appendingPathComponent("Orbit"))
        var package = try #require(try SwiftPackageFolder(opening: root))
        let editor = try package.open(gravity)
        func snapshot() throws -> [String: Data] {
            try ProjectExport.savedSwiftSources(in: package, editor: editor, text: "// gravity")
        }
        #expect(try snapshot() == files.mapValues { Data($0.utf8) })
        try Data("// added".utf8).write(to: root.appendingPathComponent("Extra.swift"))
        #expect(try snapshot()["Extra.swift"] == Data("// added".utf8))
        try Data("// external".utf8).write(to: editor.file)
        #expect(throws: ProjectProgram.Issue.changed) { try snapshot() }
        try editor.original.write(to: editor.file)
        var other = try package.open("Sources/Orbit/Other.swift")
        other.draft = Data("// draft".utf8)
        try package.storeDraft(other, at: "Sources/Orbit/Other.swift")
        #expect(throws: ProjectProgram.Issue.changed) { try snapshot() }
    }
}
