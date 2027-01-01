import Foundation
import Glibc
import Testing

private func deckFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
}

@Test func deckImportKeepsOneBoundedCopy() throws {
    let folder = try deckFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let picture = folder.appendingPathComponent("Café 🛶.png")
    let bytes = Data(repeating: 123, count: 4 * 1024 * 1024)
    try bytes.write(to: picture)
    let selected = try NativeOfficeFiles.read(NativeOfficeFiles.localURL(picture.path), format: .image)
    try (bytes + Data([0])).write(to: picture)
    #expect(selected == bytes)
    #expect(throws: OfficeFileIssue.size(.image)) { try NativeOfficeFiles.read(picture, format: .image) }
    #expect(throws: OfficeFileIssue.size(.image)) { try OfficeFileIssue.checkSize(0, format: .image) }

    let slides = folder.appendingPathComponent("Slides.pptx")
    try Data().write(to: slides)
    #expect(throws: OfficeFileIssue.size(.pptx)) { try NativeOfficeFiles.read(slides, format: .pptx) }
    let handle = try FileHandle(forWritingTo: slides)
    defer { try? handle.close() }
    let limit = 32 * 1024 * 1024
    try OfficeFileIssue.checkSize(limit, format: .pptx)
    try handle.truncate(atOffset: UInt64(limit + 1))
    #expect(throws: OfficeFileIssue.size(.pptx)) { try NativeOfficeFiles.read(slides, format: .pptx) }
}

@Test func deckImportRequiresRegularFilesAtFullPaths() throws {
    let folder = try deckFolder()
    let files = FileManager.default
    defer { try? files.removeItem(at: folder) }
    let file = folder.appendingPathComponent("Slides.pptx")
    let link = folder.appendingPathComponent("Link.pptx")
    let pipe = folder.appendingPathComponent("Pipe.pptx")
    try Data([1]).write(to: file)
    try files.createSymbolicLink(at: link, withDestinationURL: file)
    try #require(mkfifo(pipe.path, 0o600) == 0)
    for path in ["", "Slides.pptx", file.path + "\0.pptx"] {
        #expect(throws: OfficeFileIssue.path) { try NativeOfficeFiles.localURL(path) }
    }
    for invalid in [folder, link, pipe] {
        #expect(throws: OfficeFileIssue.unreadable) { try NativeOfficeFiles.read(invalid, format: .pptx) }
    }
}

@Test func deckExportsNeverOverwriteOrFollowExistingFiles() throws {
    let folder = try deckFolder()
    let files = FileManager.default
    defer { try? files.removeItem(at: folder) }
    let original = try NativeOfficeFiles.save(Data([1]), filename: "Review.pptx", in: folder)
    let link = folder.appendingPathComponent("Review 2.pptx")
    try files.createSymbolicLink(at: link, withDestinationURL: original)
    let copy = try NativeOfficeFiles.save(Data([2]), filename: "Review.pptx", in: folder)
    #expect(copy.lastPathComponent == "Review 3.pptx")
    #expect(try Data(contentsOf: original) == Data([1]))
    #expect(try Data(contentsOf: copy) == Data([2]))
    #expect(try files.destinationOfSymbolicLink(atPath: link.path) == original.path)
    for name in ["../outside.pptx", "folder/deck.pptx", "C:\\slides.pdf", ".hidden.pdf", "deck\0.pdf", "run.swift"] {
        #expect(throws: OfficeFileIssue.filename) { try NativeOfficeFiles.save(Data([3]), filename: name, in: folder) }
    }
}

@Test func canceledDeckExportWritesNothing() async throws {
    let folder = try deckFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let operation = Task.detached {
        withUnsafeCurrentTask { $0?.cancel() }
        return try NativeOfficeFiles.save(Data([1]), filename: "Canceled.pdf", in: folder)
    }
    await #expect(throws: CancellationError.self) { try await operation.value }
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
}
