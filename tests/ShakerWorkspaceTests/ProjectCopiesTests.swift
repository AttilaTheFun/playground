import Foundation
import ShakerWorkspace
import Testing

private func library(_ test: (URL) throws -> Void) throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    try test(root)
}

@Test func failedIndexWriteLeavesTheExistingLibraryAndAllowsRetry() throws {
    try library { root in
        let files = FileManager.default
        let index = root.appendingPathComponent("projects.json")
        let edits = Data("// Local edits".utf8)
        try files.createDirectory(at: index, withIntermediateDirectories: false)
        func keepCopy() throws -> String {
            try ProjectCopies.save(edits, in: root) { id in
                try Data(id.utf8).write(to: index, options: .atomic)
            }
        }
        #expect(throws: (any Error).self) { try keepCopy() }
        #expect(try files.contentsOfDirectory(atPath: root.path) == ["projects.json"])
        try files.removeItem(at: index)
        let id = try keepCopy()
        #expect(try Data(contentsOf: root.appendingPathComponent(id + "/App.swift")) == edits)
        #expect(try Data(contentsOf: index) == Data(id.utf8))
    }
}

#if os(Linux)
@Test func outOfSpaceDuringRegistrationDoesNotReportSuccess() throws {
    try library { root in
        let full = try FileHandle(forWritingTo: URL(fileURLWithPath: "/dev/full"))
        defer { try? full.close() }
        var attempted = false
        #expect(throws: (any Error).self) {
            try ProjectCopies.save(Data("// unsaved".utf8), in: root) { id in
                attempted = true
                try full.write(contentsOf: Data(id.utf8))
            }
        }
        #expect(attempted)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }
}
#endif

@Test func sharingReadsOnlyTheCurrentLibraryEntry() throws {
    try library { root in
        let files = FileManager.default
        let original = Data("// first".utf8)
        let id = try ProjectCopies.save(original, in: root) { _ in }
        let folder = root.appendingPathComponent(id)
        let updated = Data("// second".utf8)
        let source = folder.appendingPathComponent("App.swift")
        #expect(try ProjectCopies.savedSource(id: id, in: root) == original)
        var editor = try ProjectCopies.savedFile(id: id, in: root)
        #expect(editor.original == original)
        editor.draft = Data("// local draft".utf8)
        try updated.write(to: source, options: .atomic)
        #expect(throws: ProjectError.conflict) { try editor.save() }
        #expect(editor.draft == Data("// local draft".utf8))
        #expect(try ProjectCopies.savedSource(id: id, in: root) == updated)
        #expect(throws: ProjectError.self) { try ProjectCopies.savedSource(id: "../" + id, in: root) }
        let alias = UUID().uuidString
        try files.createSymbolicLink(at: root.appendingPathComponent(alias), withDestinationURL: folder)
        #expect(throws: ProjectError.self) { try ProjectCopies.savedSource(id: alias, in: root) }
        let other = try ProjectCopies.save(original, in: root) { _ in }
        try files.removeItem(at: source)
        try files.createSymbolicLink(at: source, withDestinationURL: root.appendingPathComponent(other + "/App.swift"))
        #expect(throws: ProjectError.self) { try ProjectCopies.savedSource(id: id, in: root) }
    }
}

@Test func discoverOnlyMissingLocalSources() throws {
    try library { root in
        let files = FileManager.default
        let source = Data("// saved before a crash".utf8)
        let known = try ProjectCopies.save(source, in: root) { _ in }
        let lost = try ProjectCopies.save(source, in: root) { _ in }
        let target = root.appendingPathComponent(lost)
        func folder() throws -> URL {
            let url = root.appendingPathComponent(UUID().uuidString)
            try files.createDirectory(at: url, withIntermediateDirectories: false)
            return url
        }
        _ = try folder()
        try files.createSymbolicLink(at: root.appendingPathComponent(UUID().uuidString), withDestinationURL: target)
        try files.createSymbolicLink(at: folder().appendingPathComponent("App.swift"),
                                     withDestinationURL: target.appendingPathComponent("App.swift"))
        try files.copyItem(at: target, to: root.appendingPathComponent("unrelated"))
        #expect(ProjectCopies.unindexed(in: root, excluding: [known]) == [lost])
        #expect(ProjectCopies.unindexed(in: root, excluding: [known, lost]).isEmpty)
    }
}

@Test func exampleEditsAndDeletionSurviveLaunch() throws {
    try library { root in
        let package = try #require(try ExampleLibrary.install(in: root) {
            ["Package.swift": "// example", "Game/Main.swift": "original"]
        })
        let game = package.appendingPathComponent("Game/Main.swift")
        try Data("my edit".utf8).write(to: game)
        #expect(try ExampleLibrary.install(in: root) { [:] } == package)
        #expect(try String(contentsOf: game, encoding: .utf8) == "my edit")
        try ExampleLibrary.delete(in: root)
        #expect(try ExampleLibrary.install(in: root) { [:] } == nil)
        #expect(!FileManager.default.fileExists(atPath: package.path))
    }
}

@Test func unsafeExamplePathsNeverPublishOrDeleteOutsideThePackage() throws {
    try library { root in
        #expect(throws: ProjectError.self) {
            try ExampleLibrary.install(in: root) { ["Package.swift": "", "../outside.swift": ""] }
        }
        let package = try #require(try ExampleLibrary.install(in: root) { ["Package.swift": ""] })
        try ExampleLibrary.delete(in: root)
        try FileManager.default.createSymbolicLink(at: package, withDestinationURL: root)
        #expect(throws: ProjectError.self) { try ExampleLibrary.delete(in: root) }
        #expect(FileManager.default.fileExists(atPath: root.path))
    }
}

@Test func similarlyNamedFoldersAreNotAdopted() throws {
    try library { root in
        let package = root.appendingPathComponent("BundledProjects/Examples")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try ExampleLibrary.delete(in: root) }
        #expect(FileManager.default.fileExists(atPath: package.path))
    }
}

@Test func bundledShakerRequiresAnExactSupportedReleaseOrOriginalRevision() throws {
    try library { root in
        let url = BundledShaker.shakerURL
        let version = BundledShaker.shakerVersion
        let revision = BundledShaker.shakerRevision
        #expect(url == "https://github.com/AttilaTheFun/shaker.git")
        #expect(version == "0.74.1")
        #expect(revision == "4f8403eebced871b3919f4ec0d73782e9b699c97")
        func summary(_ declaration: String) throws -> PackageSummary? {
            let source = """
            import PackageDescription
            let package = Package(
                name: "Sample",
                dependencies: [\(declaration)],
                targets: [.executableTarget(name: "Sample")])
            """
            try Data(source.utf8).write(to: root.appendingPathComponent("Package.swift"))
            let folder = try #require(try SwiftPackageFolder(opening: root))
            return folder.summary
        }
        let release = ".package(url: \"\(url)\", exact: \"\(version)\")"
        let pin = ".package(url: \"\(url)\", revision: \"\(revision)\")"
        let previous = ".package(url: \"\(url)\", exact: \"0.73.1\")"
        for declaration in [release, previous, pin] {
            let package = try #require(try summary(declaration))
            #expect(BundledShaker.usesBundledShaker(package))
            let dependency = try #require(package.dependencies.first)
            #expect(dependency.matches(url: url, exact: version) == (declaration == release))
            #expect(dependency.matches(url: url, exact: "0.73.1") == (declaration == previous))
            let encoded = try JSONEncoder().encode(dependency)
            let fields = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            #expect(Set(fields.keys) == ["identity", "requirement", "products"])
            #expect(!String(decoding: encoded, as: UTF8.self).contains("github.com"))
        }
        for other in [
            "", ".package(path: \"shaker\")", ".package(url: \"\(url)\", exact: \"0.73.0\")",
            ".package(url: \"\(url)\", exact: \"0.74.0\")",
            previous.replacingOccurrences(of: url, with: url.lowercased()),
            previous.replacingOccurrences(of: "exact:", with: "from:"),
            previous.replacingOccurrences(of: "exact:", with: "revision:"),
            previous.replacingOccurrences(of: "url:", with: "name: \"Alias\", url:"),
            previous + ", .package(path: \"Another\")",
            ".package(name: \"shaker\", url: \"\(url)\", exact: \"\(version)\")",
            ".package(url: \"\(url.lowercased())\", exact: \"\(version)\")",
            ".package(url: \"\(url)\", from: \"\(version)\")",
            ".package(url: \"\(url)\", branch: \"\(version)\")",
            ".package(url: \"\(url)\", revision: \"\(version)\")",
            ".package(url: \"\(url)\", exact: \"\(revision)\")",
            ".package(name: \"shaker\", url: \"\(url)\", revision: \"\(revision)\")",
            ".package(url: \"https://example.org/shaker.git\", revision: \"\(revision)\")",
            ".package(url: \"\(url.lowercased())\", revision: \"\(revision)\")",
            ".package(url: \"\(url)\", revision: \"\(revision.prefix(8))\")",
            ".package(url: \"\(url)\", revision: \"\(String(repeating: "0", count: 40))\")",
            pin + ", .package(path: \"Another\")",
            release + ", .package(path: \"Another\")",
        ] {
            let package = try #require(try summary(other))
            #expect(!BundledShaker.usesBundledShaker(package))
        }
        let range = ".package(url: \"\(url)\", \"\(version)\"..<\"1.0.0\")"
        #expect(try summary(range) == nil)
    }
}

@Test func localAppIsAReopenableSwiftPackageAndNeverOverwritesAnotherProject() throws {
    try library { root in
        let template = "import SwiftUI\nimport Isomer\n@main struct MyApp: App {}\nstruct CounterScreen: View { var body: some View { Text(\"Hi\") } }"
        for name in [".", "../Elsewhere", "a/b", "   ", "X\nY", "x\"y", "x\\(exit())"] {
            #expect(throws: StarterApp.Failure.self) { try StarterApp.create(named: name, in: root, counter: template) }
        }
        let url = try StarterApp.create(named: " My first app ", in: root, counter: template)
        let package = try #require(try SwiftPackageFolder(opening: url))
        #expect(package.summary?.name == "My first app")
        #expect(package.paths(forProduct: "MyApp") == ["Package.swift", StarterApp.entry])
        var file = try package.open(StarterApp.entry)
        #expect(String(decoding: file.original, as: UTF8.self).contains("@main"))
        file.draft.append(Data("\n// Human edit".utf8))
        try file.save()
        #expect(throws: StarterApp.Failure.self) {
            try StarterApp.create(named: "My first app", in: root, counter: template)
        }
        #expect(try package.open(StarterApp.entry).original == file.draft)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["My first app"])
    }
}

#if os(macOS)
@Test func projectCreationAcceptsSavePanelPrivatePathAndStillRejectsAliasedParents() throws {
    let files = FileManager.default
    let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        .appendingPathComponent("shaker-create-" + UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }

    let app = try StarterApp.create(named: "My App", in: root)
    #expect(files.fileExists(atPath: app.appendingPathComponent(StarterApp.appEntry).path))
    let alias = root.appendingPathComponent("Alias")
    try files.createSymbolicLink(at: alias, withDestinationURL: app)
    #expect(throws: ProjectError.self) { try StarterApp.create(named: "Elsewhere", in: alias) }
    #expect(!files.fileExists(atPath: app.appendingPathComponent("Elsewhere").path))
}
#endif

@Test func swiftUIApplicationTemplateUsesAStandaloneManifestAndAnEditablePreview() throws {
    try library { root in
        let url = try StarterApp.create(named: "My App", in: root)
        let folder = try #require(try SwiftPackageFolder(opening: url))
        #expect(folder.paths == ["Package.swift", StarterApp.appEntry])
        let summary = try #require(folder.summary)
        #expect(summary.products.map(\.name) == ["MyApp"])
        #expect(BundledShaker.usesBundledShaker(summary))
        let app = try folder.open(StarterApp.appEntry)
        let source = String(decoding: app.original, as: UTF8.self)
        #expect(source.contains("@main\nstruct MyApp: App"))
        #expect(source.contains("#Preview {"))
        #expect(throws: StarterApp.Failure.exists) { try StarterApp.create(named: "My App", in: root) }
        #expect(throws: (any Error).self) { try ExampleLibrary.create(["Package.swift": "other"], at: url) }
        #expect(try folder.open(StarterApp.appEntry).original == app.original)
    }
}
