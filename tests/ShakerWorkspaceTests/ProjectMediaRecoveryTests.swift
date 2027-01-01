import Foundation
import ShakerMedia
import ShakerWorkspace
import Testing
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

#if canImport(Darwin) || canImport(Glibc)
private struct RecoveryFixture {
    let package: SwiftPackageFolder
    let original: ProjectMediaRecovery
    let bytes: Data
    let imported: String
    let edited: String
    var source: URL { package.root.appendingPathComponent(original.receipt.sourcePath) }
    var live: URL { package.root.appendingPathComponent(original.receipt.path) }
    var recovery: URL { package.root.appendingPathComponent(original.receipt.recoveryName) }

    init(root: URL, audio: Bool) throws {
        _ = try ProjectTemplate.album.create(at: root)
        let project = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        let owner = "Sources/CreativeAlbum/" + (audio ? "Chime.swift" : "Daybreak.swift")
        let file = root.appendingPathComponent(owner)
        let initial = try MediaDocument(swiftSource: String(contentsOf: file, encoding: .utf8))
        let resolved = try ProjectMedia(initial, in: project)
        bytes = try Data(contentsOf: root.appendingPathComponent(resolved.path))
        let result = try ProjectMediaSave(.importSource(bytes), document: resolved.document, sourcePath: owner, in: project)
        original = try #require(result.imported)
        imported = result.source
        try Data(imported.utf8).write(to: file)
        if case .image(let recipe) = result.snapshot.document {
            let traced = try recipe.replacing(effects: [.trace(TraceSettings(colors: 4))])
            edited = try MediaDocument.image(traced.flatten()).swiftSource()
            package = result.package
        } else {
            let rendered = try ProjectMediaSave(.flatten, document: result.snapshot.document, sourcePath: owner, in: result.package)
            #expect(rendered.imported == nil)
            edited = rendered.source
            package = rendered.package
        }
        try Data(edited.utf8).write(to: file)
    }
}

private func withRecovery(audio: Bool = false, _ work: (RecoveryFixture) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".shaker")
    defer { try? FileManager.default.removeItem(at: root) }
    try work(RecoveryFixture(root: root, audio: audio))
}

@Test(arguments: [false, true])
func explicitlyParkOneUnusedImportAndRestoreBeforeSourceUndo(audio: Bool) throws {
    try withRecovery(audio: audio) { value in
        let original = value.original
        let full = try ProjectBundle.files(in: ProjectExport.sourceZIP(value.package))
        #expect(full[original.receipt.path] == value.bytes)
        let removed = try original.discard(in: value.package, source: value.edited)
        #expect(!FileManager.default.fileExists(atPath: value.live.path))
        #expect(try Data(contentsOf: value.recovery) == value.bytes)
        #expect(removed.inventory?.resourcePaths.contains(original.receipt.path) == false)
        let files = try ProjectBundle.files(in: ProjectExport.sourceZIP(removed))
        #expect(files == full.filter { $0.key != original.receipt.path })
        let restored = try original.restore(in: removed)
        #expect(try Data(contentsOf: value.live) == value.bytes)
        #expect(!FileManager.default.fileExists(atPath: value.recovery.path))
        #expect(try ProjectBundle.files(in: ProjectExport.sourceZIP(restored)) == full)
        try Data(value.imported.utf8).write(to: value.source)
        let recipe = try MediaDocument(swiftSource: value.imported)
        #expect(try ProjectMedia(recipe, in: restored).path == original.receipt.path)
        #expect(throws: ProjectMediaImport.Issue.inUse) {
            try original.discard(in: restored, source: value.imported)
        }
    }
}

@Test func staleSharedOrUnrecognizedSourceNeverRetiresAnImport() throws {
    try withRecovery { value in
        func discard() throws {
            _ = try value.original.discard(in: value.package, source: value.edited)
        }
        try Data(value.imported.utf8).write(to: value.source)
        #expect(throws: ProjectMediaImport.Issue.changed) { try discard() }
        try Data(value.edited.utf8).write(to: value.source)
        let other = "Sources/CreativeAlbum/Chime.swift"
        let file = value.package.root.appendingPathComponent(other)
        try Data(value.imported.utf8).write(to: file)
        #expect(throws: ProjectMediaImport.Issue.inUse) { try discard() }
        try Data("let path = chooseRecording()".utf8).write(to: file)
        #expect(throws: ProjectMediaImport.Issue.unknown(other)) { try discard() }
        #expect(try Data(contentsOf: value.live) == value.bytes)
        #expect(!FileManager.default.fileExists(atPath: value.recovery.path))
    }
}

@Test func aConcurrentSaveOrReplacedOriginalBlocksTheMove() throws {
    try withRecovery { value in
        func discard() throws {
            _ = try value.original.discard(in: value.package, source: value.edited)
        }
        let writer = try FileHandle(forReadingFrom: value.source)
        try #require(flock(writer.fileDescriptor, LOCK_EX | LOCK_NB) == 0)
        #expect(throws: ProjectError.busy) { try discard() }
        try writer.close()
        let alias = value.live.deletingLastPathComponent().appendingPathComponent("Shared.bmp")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: value.live)
        let withLink = try value.package.refreshed()
        #expect(throws: ProjectMediaImport.Issue.changed) {
            try value.original.discard(in: withLink, source: value.edited)
        }
        try FileManager.default.removeItem(at: alias)
        let copy = value.package.root.appendingPathComponent(".private")
        try FileManager.default.moveItem(at: value.live, to: copy)
        try FileManager.default.createSymbolicLink(at: value.live, withDestinationURL: copy)
        #expect(throws: ProjectExportError.self) { try discard() }
        try FileManager.default.removeItem(at: value.live)
        try value.bytes.write(to: value.live)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: value.live.path)
        #expect(throws: ProjectMediaImport.Issue.changed) { try discard() }
        #expect(try Data(contentsOf: value.live) == value.bytes)
        #expect(try Data(contentsOf: copy) == value.bytes)
        #expect(!FileManager.default.fileExists(atPath: value.recovery.path))
    }
}

@Test func recoveryNeverOverwritesEitherName() throws {
    try withRecovery { value in
        let other = Data("Other user file".utf8)
        try other.write(to: value.recovery)
        #expect(throws: POSIXError.self) {
            try value.original.discard(in: value.package, source: value.edited)
        }
        #expect(try Data(contentsOf: value.recovery) == other)
        #expect(try Data(contentsOf: value.live) == value.bytes)
        try FileManager.default.removeItem(at: value.recovery)
        let removed = try value.original.discard(in: value.package, source: value.edited)
        try other.write(to: value.live)
        #expect(throws: POSIXError.self) { try value.original.restore(in: removed) }
        #expect(try Data(contentsOf: value.recovery) == value.bytes)
        #expect(try Data(contentsOf: value.live) == other)
    }
}
#endif
