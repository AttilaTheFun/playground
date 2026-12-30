import Foundation
import ShakerWorkspace
import Testing

private struct AutosaveFixture {
    let support: URL
    let project: URL
    let source: URL
    let original = Data("// café 🪐\n".utf8)

    init() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        support = root.appendingPathComponent("Support", isDirectory: true)
        project = root.appendingPathComponent("App", isDirectory: true)
        source = project.appendingPathComponent("Main.swift")
        for folder in [support, project] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try original.write(to: source)
        try Data("// package".utf8).write(to: project.appendingPathComponent("Package.swift"))
    }

    func clean() { try? FileManager.default.removeItem(at: support.deletingLastPathComponent()) }
    func open() throws -> ProjectFile? { try SwiftPackageFolder(opening: project)?.open("Main.swift") }
    func contents() throws -> Data { try Data(contentsOf: source) }
    @MainActor func history(_ saves: EditorAutosave) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: saves.directory, includingPropertiesForKeys: nil)
    }
}

@MainActor @Test func typingAheadOfAutosaveAndQuittingKeepsTheLastEditAndUndo() async throws {
    let f = try AutosaveFixture()
    defer { f.clean() }
    var file = try f.open()
    let saves = EditorAutosave(applicationSupport: f.support)
    var draft = SourceDraft(String(decoding: f.original, as: UTF8.self))
    try saves.flush(file: &file, draft: draft)
    #expect(!FileManager.default.fileExists(atPath: saves.directory.path))
    draft.type("one")
    let baseline = try #require(file)
    let pending = try #require(try saves.begin(file: baseline, draft: draft))
    draft.endTyping()
    draft.type("two")
    try saves.flush(file: &file, draft: draft)
    await pending.wait()
    #expect(try !saves.finish(pending, file: &file))
    #expect(try f.contents() == Data("two".utf8))
    #expect(file?.original == Data("two".utf8))
    #expect(draft.canUndo)
    draft.undo()
    try saves.flush(file: &file, draft: draft)
    #expect(try f.contents() == Data("one".utf8))
    draft.redo()
    try saves.flush(file: &file, draft: draft)
    #expect(try f.contents() == Data("two".utf8))
    let copies = try f.history(saves)
    #expect(copies.count == 1)
    let recovery = try #require(copies.first)
    #expect(try Data(contentsOf: recovery) == f.original)
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.project.path).sorted() == ["Main.swift", "Package.swift"])
}

@MainActor @Test func undoWhileAutosaveIsInFlightWritesTheOldBytesBack() async throws {
    let f = try AutosaveFixture()
    defer { f.clean() }
    var file = try f.open()
    var draft = SourceDraft(String(decoding: f.original, as: UTF8.self))
    let connection = EditorConnection(file: f.source, read: { draft }, write: { draft = $0 })
    let saves = EditorAutosave(applicationSupport: f.support)
    _ = try connection.replace("a new version", revision: draft.revision)
    let baseline = try #require(file)
    let pending = try #require(try saves.begin(file: baseline, draft: draft))
    draft.undo()
    await pending.wait()
    #expect(try saves.finish(pending, file: &file))
    #expect(draft.canRedo)
    try saves.flush(file: &file, draft: draft)
    #expect(try f.contents() == f.original)
    #expect(try f.history(saves).count == 1)
    let nextSession = EditorAutosave(applicationSupport: f.support)
    draft.redo()
    try nextSession.flush(file: &file, draft: draft)
    #expect(try f.history(nextSession).count == 2)
}

@MainActor @Test func aCompetingWriterAndAReplacedFolderBothStopAutosave() throws {
    let f = try AutosaveFixture()
    defer { f.clean() }
    let saves = EditorAutosave(applicationSupport: f.support)
    var file = try f.open()
    let draft = SourceDraft("my version")
    let theirs = Data("another writer".utf8)
    try theirs.write(to: f.source, options: .atomic)
    #expect(throws: ProjectError.conflict) { try saves.flush(file: &file, draft: draft) }
    #expect(saves.pending == nil)
    #expect(try f.contents() == theirs)
    #expect(file?.original == f.original)
    #expect(draft.text == "my version")
    try FileManager.default.moveItem(at: f.project, to: f.support.appendingPathComponent("Moved"))
    try FileManager.default.createDirectory(at: f.project, withIntermediateDirectories: false)
    try f.original.write(to: f.source)
    #expect(throws: (any Error).self) { try saves.flush(file: &file, draft: draft) }
    #expect(try f.contents() == f.original)
}

@MainActor @Test func aWriteFailureNeverPrunesAnOlderRecoveryCopy() throws {
    let f = try AutosaveFixture()
    defer { f.clean() }
    let fm = FileManager.default
    let saves = EditorAutosave(applicationSupport: f.support)
    var file = try f.open()
    try saves.flush(file: &file, draft: SourceDraft("first"))
    let old = try #require(try f.history(saves).first)
    try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: old.path)
    for _ in 0..<1_000 {
        try Data().write(to: saves.directory.appendingPathComponent("Original — test — \(UUID().uuidString).swift"))
    }
    let unrelated = saves.directory.appendingPathComponent("MyNotes.swift")
    try Data("notes".utf8).write(to: unrelated)
    let next = EditorAutosave(applicationSupport: f.support)
    try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: f.source.path)
    let draft = SourceDraft("latest")
    #expect(throws: (any Error).self) { try next.flush(file: &file, draft: draft) }
    #expect(try f.contents() == Data("first".utf8))
    #expect(try Data(contentsOf: old) == f.original)
    #expect(try f.history(next).count == 1_002)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.source.path)
    try next.flush(file: &file, draft: draft)
    #expect(try f.contents() == Data("latest".utf8))
    #expect(try f.history(next).count == 1_001)
    // The oldest copy belongs to another open editor. Retire newer copies
    // from closed sessions in preference to that one.
    withExtendedLifetime(saves) {}
    #expect(try Data(contentsOf: old) == f.original)
    #expect(try Data(contentsOf: unrelated) == Data("notes".utf8))
}

@MainActor @Test func redirectedRecoveryFolderDoesNotReachTheProject() throws {
    let f = try AutosaveFixture()
    defer { f.clean() }
    let saves = EditorAutosave(applicationSupport: f.support)
    var file = try f.open()
    try FileManager.default.createSymbolicLink(at: saves.directory.deletingLastPathComponent(), withDestinationURL: f.project)
    #expect(throws: EditorAutosave.Failure.recovery) {
        try saves.flush(file: &file, draft: SourceDraft("my version"))
    }
    #expect(try f.contents() == f.original)
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.project.path).sorted() == ["Main.swift", "Package.swift"])
}
