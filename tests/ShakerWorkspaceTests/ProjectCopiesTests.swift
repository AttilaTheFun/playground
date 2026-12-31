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
        let url = OrbitExample.shakerURL
        let version = OrbitExample.shakerVersion
        let revision = OrbitExample.shakerRevision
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
            #expect(OrbitExample.usesBundledShaker(package))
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
            #expect(!OrbitExample.usesBundledShaker(package))
        }
        let range = ".package(url: \"\(url)\", \"\(version)\"..<\"1.0.0\")"
        #expect(try summary(range) == nil)
    }
}

private func orbitCatalog(adding path: String? = nil) throws -> Data {
    var files = [
        "Package.swift": "// manifest",
        "Orbit/OrbitApp.swift": "// app",
        "Orbit/Abilities/Gravity.swift": "// gravity",
        "LICENSE": "license",
        "OrbitCredits.txt": "credits",
    ]
    if let path { files[path] = "unexpected" }
    return try JSONEncoder().encode(files)
}

@Test func aFreshOrbitCopyUsesEveryBundledFileAndLeavesTheOriginalAndOptOutAlone() throws {
    try library { temporary in
        let root = temporary.resolvingSymlinksInPath()
        let files = FileManager.default
        let previous = try OrbitExample.install(in: root) { try orbitCatalog() }
        let original = try #require(previous.url)
        let gravity = original.appendingPathComponent("Orbit/Abilities/Gravity.swift")
        let edit = Data("my custom gravity".utf8)
        try edit.write(to: gravity)
        _ = try OrbitExample.setRemoved(true, in: root)
        let catalog = try orbitCatalog(adding: "Orbit/Rendering/NewView.swift")
        let expected = try JSONDecoder().decode([String: String].self, from: catalog)
        let choice = root.appendingPathComponent("Fresh Orbit #50%", isDirectory: true)
        let copy = try OrbitExample.saveFreshCopy(to: choice) { catalog }
        #expect(copy.path == choice.path)
        let exported = try #require(try SwiftPackageFolder(opening: copy, includingResources: true))
        let inventory = try #require(exported.inventory)
        #expect(inventory.resourcePaths == ["LICENSE", "OrbitCredits.txt"])
        #expect(Set(exported.paths).union(inventory.resourcePaths) == Set(expected.keys))
        #expect(Set(try files.subpathsOfDirectory(atPath: copy.path)) == Set(expected.keys).union(inventory.directories))
        for (path, source) in expected {
            #expect(try Data(contentsOf: copy.appendingPathComponent(path)) == Data(source.utf8))
        }
        #expect(try OrbitExample.install(in: root) { throw ProjectError.missing } == .removed)
        #expect(try OrbitExample.setRemoved(false, in: root) == previous)
        #expect(try Data(contentsOf: gravity) == edit)
        #expect(!files.fileExists(atPath: original.appendingPathComponent("Orbit/Rendering/NewView.swift").path))
        #expect(throws: CocoaError.self) { try OrbitExample.saveFreshCopy(to: original) { catalog } }
        #expect(try Data(contentsOf: gravity) == edit)

        try files.removeItem(at: original)
        _ = try OrbitExample.saveFreshCopy(to: root.appendingPathComponent("Another copy")) { catalog }
        #expect(try OrbitExample.install(in: root) { throw ProjectError.missing } == .missing)
        #expect(!files.fileExists(atPath: original.path))
    }
}

@Test func freshOrbitRejectsOccupiedAndRedirectedDestinationsWithoutMerging() throws {
    try library { temporary in
        let root = temporary.resolvingSymlinksInPath()
        let files = FileManager.default
        let existing = root.appendingPathComponent("Existing", isDirectory: true)
        let alias = root.appendingPathComponent("Alias", isDirectory: true)
        let dangling = root.appendingPathComponent("Dangling")
        let document = root.appendingPathComponent("My document")
        try files.createDirectory(at: existing, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: alias, withDestinationURL: existing)
        try files.createSymbolicLink(at: dangling, withDestinationURL: root.appendingPathComponent("Missing"))
        try Data("keep me".utf8).write(to: document)
        for destination in [existing, alias, alias.appendingPathComponent("Fresh"), dangling, document] {
            #expect(throws: (any Error).self) {
                try OrbitExample.saveFreshCopy(to: destination) { try orbitCatalog() }
            }
        }
        #expect(try files.contentsOfDirectory(atPath: existing.path).isEmpty)
        #expect(try files.destinationOfSymbolicLink(atPath: dangling.path).hasSuffix("Missing"))
        #expect(try Data(contentsOf: document) == Data("keep me".utf8))
        let late = root.appendingPathComponent("Chosen")
        #expect(throws: (any Error).self) {
            try OrbitExample.saveFreshCopy(to: late) {
                try files.createDirectory(at: late, withIntermediateDirectories: false)
                return try orbitCatalog()
            }
        }
        #expect(try files.contentsOfDirectory(atPath: late.path).isEmpty)
        try files.removeItem(at: late)
        #expect(throws: (any Error).self) {
            try OrbitExample.saveFreshCopy(to: late) {
                try files.createSymbolicLink(at: late, withDestinationURL: root.appendingPathComponent("Missing"))
                return try orbitCatalog()
            }
        }
        #expect(try files.destinationOfSymbolicLink(atPath: late.path).hasSuffix("Missing"))
        #expect(Set(try files.contentsOfDirectory(atPath: root.path)) == ["Existing", "Alias", "Dangling", "My document", "Chosen"])
    }
}

@Test func freshOrbitCannotFollowAParentReplacedWhileReadingTheCatalog() throws {
    try library { temporary in
        let files = FileManager.default
        let root = temporary.resolvingSymlinksInPath()
        let parent = root.appendingPathComponent("Chosen")
        let moved = root.appendingPathComponent("Moved")
        try files.createDirectory(at: parent, withIntermediateDirectories: false)
        #expect(throws: ProjectError.conflict) {
            try OrbitExample.saveFreshCopy(to: parent.appendingPathComponent("Orbit")) {
                try files.moveItem(at: parent, to: moved)
                try files.createDirectory(at: parent, withIntermediateDirectories: false)
                return try orbitCatalog()
            }
        }
        #expect(try files.contentsOfDirectory(atPath: parent.path).isEmpty)
        #expect(try files.contentsOfDirectory(atPath: moved.path).isEmpty)
    }
}

@Test func freshOrbitNeverPublishesIncompleteOrUnsafeFiles() throws {
    try library { temporary in
        let root = temporary.resolvingSymlinksInPath()
        let choice = root.appendingPathComponent("Fresh")
        for path in ["Orbit/../\u{301}outside.swift", "Orbit/.hidden/Bad.swift", "Orbit/Bad\\File.swift",
                     "Orbit/Bad\0.swift", "Orbit/OrbitApp.swift/Nested.swift", "Orbit/ORBITAPP.swift",
                     "Orbit/Assets.bin", "Unexpected.swift", "Shaker/../Other.swift",
                     "Shaker/Package.swift", "Shaker/Sources/ShakerWorld/World.swift"] {
            #expect(throws: (any Error).self) {
                try OrbitExample.saveFreshCopy(to: choice) { try orbitCatalog(adding: path) }
            }
        }
        let valid = try JSONDecoder().decode([String: String].self, from: orbitCatalog())
        for key in valid.keys {
            var damaged = valid
            damaged.removeValue(forKey: key)
            #expect(throws: ProjectError.unsafeFile) {
                try OrbitExample.saveFreshCopy(to: choice) { try JSONEncoder().encode(damaged) }
            }
        }
        #expect(throws: ProjectError.oversized) {
            try OrbitExample.saveFreshCopy(to: choice) { Data(repeating: 0, count: 2_000_000) }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        _ = try OrbitExample.saveFreshCopy(to: choice) { try orbitCatalog() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Fresh"])
    }
}

@Test func orbitSurvivesEditsRemovalAndRestoreIndependentlyOfExamples() throws {
    try library { root in
        let files = FileManager.default
        let other = root.appendingPathComponent("Orbit")
        try files.createDirectory(at: other, withIntermediateDirectories: false)
        let original = other.appendingPathComponent("Package.swift")
        try Data("// user's own Orbit".utf8).write(to: original)
        _ = try ExampleLibrary.install(in: root) { ["Package.swift": "// examples"] }
        try ExampleLibrary.delete(in: root)

        let project = try OrbitExample.install(in: root) { try orbitCatalog() }
        let folder = try #require(project.url)
        let source = folder.appendingPathComponent("Orbit/Abilities/Gravity.swift")
        #expect(!files.fileExists(atPath: folder.appendingPathComponent("Shaker").path))
        // A previous installation or a user may have vendored a dependency.
        // Restoring visibility must leave those edits alone too.
        let dependency = folder.appendingPathComponent("Shaker/Sources/ShakerWorld/World.swift")
        try files.createDirectory(at: dependency.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("// my gravity".utf8).write(to: source)
        try Data("// my world".utf8).write(to: dependency)
        func reopen() throws -> OrbitExample {
            try OrbitExample.install(in: root) { throw ProjectError.missing }
        }
        #expect(try reopen() == project)
        #expect(try OrbitExample.setRemoved(true, in: root) == .removed)
        #expect(try reopen() == .removed)
        #expect(try String(contentsOf: source, encoding: .utf8) == "// my gravity")
        #expect(try OrbitExample.setRemoved(false, in: root) == project)
        #expect(try reopen() == project)
        #expect(try String(contentsOf: dependency, encoding: .utf8) == "// my world")
        #expect(try String(contentsOf: original, encoding: .utf8) == "// user's own Orbit")
        #expect(try ExampleLibrary.install(in: root) { [:] } == nil)

        try files.removeItem(at: folder)
        #expect(try reopen() == .missing)
        #expect(throws: ProjectError.missing) { try OrbitExample.setRemoved(false, in: root) }
        #expect(!files.fileExists(atPath: folder.path))
    }
}

@Test func aBadOrbitCatalogIsRetryableAndNeverPublishesPartialFiles() throws {
    try library { root in
        let files = FileManager.default
        #expect(throws: (any Error).self) {
            try OrbitExample.install(in: root) { Data("{".utf8) }
        }
        for path in ["../other.swift", "Orbit//extra.swift", "Orbit/../a.swift", "sub/LICENSE", "secret.txt"] {
            #expect(throws: ProjectError.unsafeFile) {
                try OrbitExample.install(in: root) { try orbitCatalog(adding: path) }
            }
        }
        #expect(try files.contentsOfDirectory(atPath: root.path).isEmpty)
        let first = try OrbitExample.install(in: root) { try orbitCatalog() }
        #expect(first.url != nil)
    }
}

@Test func orbitDoesNotAdoptAnUnmarkedDirectoryOrFollowLinksOnRestore() throws {
    try library { root in
        let files = FileManager.default
        let parent = root.appendingPathComponent("BundledOrbit")
        let folder = parent.appendingPathComponent("Orbit")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(throws: (any Error).self) {
            try OrbitExample.install(in: root) { try orbitCatalog() }
        }
        #expect(try files.contentsOfDirectory(atPath: folder.path).isEmpty)
        try files.removeItem(at: parent)
        _ = try OrbitExample.install(in: root) { try orbitCatalog() }
        _ = try OrbitExample.setRemoved(true, in: root)
        try files.removeItem(at: folder)
        try files.createSymbolicLink(at: folder, withDestinationURL: root)
        #expect(throws: ProjectError.unsafeFile) { try OrbitExample.setRemoved(false, in: root) }
        try files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        let marker = parent.appendingPathComponent(".shaker-orbit")
        let other = root.appendingPathComponent("my-file")
        try Data("my data".utf8).write(to: other)
        try files.removeItem(at: marker)
        try files.createSymbolicLink(at: marker, withDestinationURL: other)
        #expect(throws: ProjectError.unsafeFile) { try OrbitExample.setRemoved(false, in: root) }
        #expect(try String(contentsOf: other, encoding: .utf8) == "my data")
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
        #expect(OrbitExample.usesBundledShaker(summary))
        let app = try folder.open(StarterApp.appEntry)
        let source = String(decoding: app.original, as: UTF8.self)
        #expect(source.contains("@main\nstruct MyApp: App"))
        #expect(source.contains("#Preview {"))
        #expect(throws: StarterApp.Failure.exists) { try StarterApp.create(named: "My App", in: root) }
        #expect(throws: (any Error).self) { try ExampleLibrary.create(["Package.swift": "other"], at: url) }
        #expect(try folder.open(StarterApp.appEntry).original == app.original)
    }
}
