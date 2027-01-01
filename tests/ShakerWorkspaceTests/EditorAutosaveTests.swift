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

@MainActor @Test func autosavePreservesEachDiskVersionAfterReloadAndConflictRecovery() throws {
    let f = try AutosaveFixture()
    defer { f.clean() }
    let saves = EditorAutosave(applicationSupport: f.support)
    var file = try f.open()
    try saves.flush(file: &file, draft: SourceDraft("one"))
    let external = Data("changed on disk".utf8)
    try external.write(to: f.source, options: .atomic)
    #expect(try file?.refresh() == true)
    try saves.flush(file: &file, draft: SourceDraft("two"))
    let newest = Data("another editor".utf8)
    try newest.write(to: f.source, options: .atomic)
    let mine = SourceDraft("mine")
    #expect(throws: ProjectError.conflict) { try saves.flush(file: &file, draft: mine) }
    #expect(try f.history(saves).count == 2)
    // The editor explicitly chooses its own draft after reading the conflict.
    file = try f.open()
    try saves.flush(file: &file, draft: mine)
    try saves.flush(file: &file, draft: SourceDraft("and one more keystroke"))
    let copies = try f.history(saves).map { try Data(contentsOf: $0) }
    #expect(copies.count == 3)
    #expect(Set(copies) == [f.original, external, newest])
    #expect(try f.contents() == Data("and one more keystroke".utf8))
}

@MainActor @Test func autosaveRecognizesMatchingExternalSaveBeforeTheNextKeystroke() throws {
    let f = try AutosaveFixture()
    defer { f.clean() }
    let saves = EditorAutosave(applicationSupport: f.support)
    var file = try f.open()
    try saves.flush(file: &file, draft: SourceDraft("one"))
    let shared = Data("same result".utf8)
    try shared.write(to: f.source, options: .atomic)
    try saves.flush(file: &file, draft: SourceDraft("same result"))
    #expect(try f.history(saves).count == 1)
    try saves.flush(file: &file, draft: SourceDraft("new change"))
    #expect(try Set(f.history(saves).map { try Data(contentsOf: $0) }) == [f.original, shared])
}

@MainActor @Test func autosaveAcceptsALinkedHomeAndRejectsARedirectedBackupLeaf() throws {
    let f = try AutosaveFixture()
    defer { f.clean() }
    let fm = FileManager.default
    let home = f.support.deletingLastPathComponent()
    let link = home.appendingPathComponent("LinkedHome", isDirectory: true)
    try fm.createSymbolicLink(at: link, withDestinationURL: home)
    let saves = EditorAutosave(applicationSupport: link.appendingPathComponent("Support", isDirectory: true))
    #expect(saves.directory.deletingLastPathComponent().deletingLastPathComponent().path == f.support.path)
    var file = try f.open()
    try saves.flush(file: &file, draft: SourceDraft("one"))
    let first = try #require(try f.history(saves).first)
    #expect(try Data(contentsOf: first) == f.original)
    try fm.moveItem(at: saves.directory, to: home.appendingPathComponent("History"))
    try fm.createSymbolicLink(at: saves.directory, withDestinationURL: f.project)
    #expect(throws: EditorAutosave.Failure.recovery) {
        try saves.flush(file: &file, draft: SourceDraft("two"))
    }
    #expect(try f.contents() == Data("one".utf8))
    #expect(try fm.contentsOfDirectory(atPath: f.project.path).sorted() == ["Main.swift", "Package.swift"])
}

@MainActor @Test func autosaveExplainsWhenApplicationSupportIsInTheProject() throws {
    let f = try AutosaveFixture()
    defer { f.clean() }
    let saves = EditorAutosave(applicationSupport: f.project)
    var file = try f.open()
    #expect(throws: EditorAutosave.Failure.overlap) {
        try saves.flush(file: &file, draft: SourceDraft("mine"))
    }
    #expect(!FileManager.default.fileExists(atPath: saves.directory.deletingLastPathComponent().path))
    #expect(try f.contents() == f.original)
}

@MainActor @Test func autosaveProtectsEveryOpenVersionAndResumesAfterClosure() throws {
    let f = try AutosaveFixture()
    defer { f.clean() }
    var file = try f.open()
    var first: EditorAutosave? = EditorAutosave(applicationSupport: f.support)
    try first?.flush(file: &file, draft: SourceDraft("one"))
    let second = EditorAutosave(applicationSupport: f.support)
    let original = try #require(try f.history(second).first)
    // Model a full history with a sparse file, without loading 128 MiB.
    let handle = try FileHandle(forWritingTo: original)
    try handle.truncate(atOffset: 128 * 1024 * 1024)
    try handle.close()
    let edit = SourceDraft("two")
    #expect(throws: EditorAutosave.Failure.capacity) {
        try second.flush(file: &file, draft: edit)
    }
    #expect(try f.contents() == Data("one".utf8))
    #expect(try f.history(second) == [original])
    #expect(second.pending == nil)
    withExtendedLifetime(first) {}
    first = nil
    try second.flush(file: &file, draft: edit)
    #expect(try f.contents() == Data("two".utf8))
    #expect(!FileManager.default.fileExists(atPath: original.path))
    let last = try #require(try f.history(second).first)
    #expect(try Data(contentsOf: last) == Data("one".utf8))
}

@MainActor @Test func openingAnotherProjectPreservesAPausedDraftUntilDiscardIsConfirmed() throws {
    for conflict in [true, false] {
        let first = try AutosaveFixture()
        defer { first.clean() }
        let next = try AutosaveFixture()
        defer { next.clean() }
        var package = try SwiftPackageFolder(opening: first.project)
        var file = try package?.beginEditing("Main.swift")
        var draft = SourceDraft(String(decoding: first.original, as: UTF8.self))
        draft.type("// keep this edit")
        let saves = EditorAutosave(applicationSupport: first.support)
        let disk = conflict ? Data("// another author".utf8) : first.original
        if conflict {
            try disk.write(to: first.source, options: .atomic)
        } else {
            // A recovery copy cannot be made. The editor must pause even
            // though nobody has changed the source file.
            try Data().write(to: first.support.appendingPathComponent("Shaker Backups"), options: .withoutOverwriting)
        }
        var selected = first.project
        let pending = EditorChanges.beforeLeaving(flush: {
            do {
                try saves.flush(file: &file, draft: draft)
                return true
            } catch { return false }
        }, inspect: {
            EditorChanges(file: file, draft: draft, package: package)
        }, proceed: { selected = next.project })

        let question = try #require(pending)
        #expect(question.names == ["Main.swift"])
        #expect(selected == first.project)
        #expect(try !question.resolve(.cancel, file: &file, draft: draft, package: &package))
        #expect(file?.file == first.source)
        #expect(draft.text == "// keep this edit")
        #expect(draft.canUndo)
        #expect(try first.contents() == disk)
        #expect(try next.contents() == next.original)
        let second = EditorChanges.beforeLeaving(flush: { false }, inspect: {
            EditorChanges(file: file, draft: draft, package: package)
        }, proceed: { selected = next.project })
        #expect(selected == first.project)
        let approved = try #require(second)
        if try approved.resolve(.discard, file: &file, draft: draft, package: &package) {
            file = try next.open()
            selected = next.project
        }
        #expect(selected == next.project)
        #expect(file?.file == next.source)
        #expect(try first.contents() == disk)
        #expect(try next.contents() == next.original)
    }
}

@MainActor @Test func openingAnotherProjectFlushesTheLastKeystrokeAndChecksParkedFiles() throws {
    let first = try AutosaveFixture()
    defer { first.clean() }
    let saves = EditorAutosave(applicationSupport: first.support)
    var package = try SwiftPackageFolder(opening: first.project)
    var file = try package?.beginEditing("Main.swift")
    let draft = SourceDraft("// last keystroke")
    var opened = 0
    func request() -> EditorChanges? {
        EditorChanges.beforeLeaving(flush: {
            do {
                try saves.flush(file: &file, draft: draft)
                return true
            } catch { return false }
        }, inspect: {
            EditorChanges(file: file, draft: draft, package: package)
        }, proceed: { opened += 1 })
    }
    let saved = request()
    #expect(saved == nil)
    #expect(opened == 1)
    #expect(try first.contents() == Data(draft.text.utf8))

    var manifest = try #require(try package?.beginEditing("Package.swift"))
    manifest.draft = Data("// unsaved".utf8)
    try package?.storeDraft(manifest, at: "Package.swift")
    let pending = request()
    #expect(pending?.names == ["Package.swift"])
    #expect(opened == 1)
}
