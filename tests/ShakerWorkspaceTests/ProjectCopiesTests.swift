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
