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
}

@Test func deckImportRequiresRegularFilesAtFullPaths() throws {
    let folder = try deckFolder()
    let files = FileManager.default
    defer { try? files.removeItem(at: folder) }
    let file = folder.appendingPathComponent("Slides.png")
    let link = folder.appendingPathComponent("Link.png")
    let pipe = folder.appendingPathComponent("Pipe.png")
    try Data([1]).write(to: file)
    try files.createSymbolicLink(at: link, withDestinationURL: file)
    try #require(mkfifo(pipe.path, 0o600) == 0)
    for path in ["", "Slides.png", file.path + "\0.png"] {
        #expect(throws: OfficeFileIssue.path) { try NativeOfficeFiles.localURL(path) }
    }
    for invalid in [folder, link, pipe] {
        #expect(throws: OfficeFileIssue.unreadable) { try NativeOfficeFiles.read(invalid, format: .image) }
    }
}
