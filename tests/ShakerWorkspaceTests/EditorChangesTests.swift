import Foundation
import ShakerWorkspace
import Testing
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

private func editorFixture(_ test: (URL) throws -> Void) throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = root.appendingPathComponent("Project")
    try files.createDirectory(at: folder.appendingPathComponent("Sources"), withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    try Data("// original".utf8).write(to: folder.appendingPathComponent("Package.swift"))
    try Data("start".utf8).write(to: folder.appendingPathComponent("Sources/Main.swift"))
    try test(folder.resolvingSymlinksInPath())
}

@MainActor @Test func cancelKeepsTheAgentDraftAndUndoAndAnOldAnswerCannotDiscardNewEdits() throws {
    try editorFixture { folder in
        let url = folder.appendingPathComponent("Sources/Main.swift")
        var file: ProjectFile? = try ProjectFile(opening: url)
        var package: SwiftPackageFolder?
        var draft = SourceDraft("start")
        let editor = EditorConnection(file: url, read: { draft }, write: { draft = $0 })
        let first = try editor.replace("from the agent", revision: draft.revision)
        let question = EditorChanges(file: file, draft: draft, package: package)
        #expect(question.names == ["Main.swift"])
        #expect(try !question.resolve(.cancel, file: &file, draft: draft, package: &package))
        #expect(try editor.inspect().revision == first.revision)
        #expect(draft.canUndo)
        let second = try editor.replace("new edit", revision: first.revision)
        for choice in [EditorChanges.Choice.save, .discard] {
            #expect(throws: EditorChanges.Failure.self) {
                try question.resolve(choice, file: &file, draft: draft, package: &package)
            }
        }
        #expect(try editor.inspect().revision == second.revision)
        draft.undo()
        #expect(draft.text == "from the agent")
        #expect(throws: EditorChanges.Failure.self) {
            try question.resolve(.discard, file: &file, draft: draft, package: &package)
        }
        let current = EditorChanges(file: file, draft: draft, package: package)
        #expect(try current.resolve(.discard, file: &file, draft: draft, package: &package))
        // A new destination may itself fail to open.
        #expect(draft.canUndo && draft.canRedo)
        #expect(try Data(contentsOf: url) == Data("start".utf8))
    }
}

private func parkedManifest(_ root: URL) throws -> SwiftPackageFolder {
    var package = try #require(try SwiftPackageFolder(opening: root))
    var manifest = try package.beginEditing("Package.swift")
    manifest.draft = Data("// changed".utf8)
    try package.storeDraft(manifest, at: "Package.swift")
    return package
}

@Test func saveAllIncludesParkedEditsAndTheLatestTyping() throws {
    try editorFixture { folder in
        var package: SwiftPackageFolder? = try parkedManifest(folder)
        var file = try package?.beginEditing("Sources/Main.swift")
        var draft = SourceDraft("start")
        draft.type("latest")
        let question = EditorChanges(file: file, draft: draft, package: package)
        #expect(question.names == ["Sources/Main.swift", "Package.swift"])
        #expect(try question.resolve(.save, file: &file, draft: draft, package: &package))
        #expect(file?.original == Data("latest".utf8))
        #expect(draft.canUndo)
        #expect(try package?.open("Sources/Main.swift").original == Data("latest".utf8))
        #expect(try package?.open("Package.swift").original == Data("// changed".utf8))
        #expect(EditorChanges(file: file, draft: draft, package: package).names.isEmpty)
    }
}

@Test func closeRefusesAnExternalReplacementBeforeSavingEitherFile() throws {
    try editorFixture { folder in
        var package: SwiftPackageFolder? = try parkedManifest(folder)
        var file = try package?.beginEditing("Sources/Main.swift")
        let draft = SourceDraft("my source")
        let question = EditorChanges(file: file, draft: draft, package: package)
        let manifest = folder.appendingPathComponent("Package.swift")
        try Data("// external".utf8).write(to: manifest, options: .atomic)
        #expect(throws: EditorChanges.Failure.self) {
            try question.resolve(.save, file: &file, draft: draft, package: &package)
        }
        #expect(try package?.open("Sources/Main.swift").original == Data("start".utf8))
        #expect(try Data(contentsOf: manifest) == Data("// external".utf8))
        #expect(try package?.beginEditing("Package.swift").draft == Data("// changed".utf8))
        #expect(file?.original == Data("start".utf8))
    }
}

@Test func closeWithOnlyParkedEditsCannotSaveIntoAReplacementCheckout() throws {
    try editorFixture { folder in
        var package: SwiftPackageFolder? = try parkedManifest(folder)
        var file: ProjectFile?
        let draft = SourceDraft()
        let question = EditorChanges(file: file, draft: draft, package: package)
        let original = folder.deletingLastPathComponent().appendingPathComponent("old")
        try FileManager.default.moveItem(at: folder, to: original)
        try FileManager.default.copyItem(at: original, to: folder)
        #expect(throws: EditorChanges.Failure.self) {
            try question.resolve(.save, file: &file, draft: draft, package: &package)
        }
        #expect(try Data(contentsOf: folder.appendingPathComponent("Package.swift")) == Data("// original".utf8))
        #expect(package?.unsavedCount == 1)
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.moveItem(at: original, to: folder)
        #expect(try question.resolve(.save, file: &file, draft: draft, package: &package))
        #expect(package?.unsavedCount == 0)
    }
}

#if canImport(Darwin) || canImport(Glibc)
@Test func aLateLockFailureRetainsOnlyTheUnwrittenEditsForRetry() throws {
    try editorFixture { folder in
        var package: SwiftPackageFolder? = try parkedManifest(folder)
        var file = try package?.beginEditing("Sources/Main.swift")
        let draft = SourceDraft("latest")
        let question = EditorChanges(file: file, draft: draft, package: package)
        let other = try FileHandle(forReadingFrom: folder.appendingPathComponent("Package.swift"))
        do {
            defer { try? other.close() }
            try #require(flock(other.fileDescriptor, LOCK_EX | LOCK_NB) == 0)
            #expect(throws: EditorChanges.Failure.self) {
                try question.resolve(.save, file: &file, draft: draft, package: &package)
            }
        }
        #expect(file?.original == Data("latest".utf8))
        #expect(try package?.open("Sources/Main.swift").original == Data("latest".utf8))
        let retry = EditorChanges(file: file, draft: draft, package: package)
        #expect(retry.names == ["Package.swift"])
        #expect(try retry.resolve(.save, file: &file, draft: draft, package: &package))
        #expect(package?.unsavedCount == 0)
    }
}
#endif
