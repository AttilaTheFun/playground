import Foundation
import ShakerMedia
import ShakerWorkspace
import Testing

@Test func audioEditsKeepTheRecordingOutsideTheSourceAndDetectReplacement() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".shaker")
    _ = try ProjectTemplate.library.create(at: dir)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = "Resources/ProjectLibrary/Take.wav"
    let recording = dir.appendingPathComponent(path)
    let bytes = try PCMBuffer(sampleRate: 44_100, channels: 1, samples: [320, 512, 804]).wav()
    try bytes.write(to: recording)
    let audio = MediaDocument.audio(AudioRecipe(source: .resource(path)))
    let swift = dir.appendingPathComponent("Sources/ProjectLibrary/Take.swift")
    try Data(audio.swiftSource().utf8).write(to: swift)
    let package = try #require(try SwiftPackageFolder(opening: dir, includingResources: true))
    let content = try ProjectContent.read(package)
    let entry = try #require(content.items.first { $0.name == "Take" })
    let recipe = try #require(content.media(entry))
    let snapshot = try ProjectMedia(recipe, in: package)
    guard case .audio(let input) = snapshot.document else { Issue.record("Wrong medium"); return }
    let edited = try input.replacing(effects: [.reverse, .gain(0.5)])
    let source = try MediaDocument.audio(edited).swiftSource()
    #expect(source.contains(path))
    #expect(!source.contains("base64"))
    #expect(try edited.render().samples == [402, 256, 160])
    #expect(try edited.freeze().unfreeze().render() == edited.render())
    #expect(try edited.flatten().resourcePath == nil)
    try snapshot.check(in: package)
    #expect(try Data(contentsOf: recording) == bytes)
    try PCMBuffer(sampleRate: 44_100, channels: 1, samples: [1, 2, 3]).wav().write(to: recording)
    #expect(throws: ProjectExportError.self) { try snapshot.check(in: package) }
    #expect(try edited.render().samples == [402, 256, 160])
}

@Test func referencedImagesRequireARegularIndexedResource() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".shaker")
    _ = try ProjectTemplate.library.create(at: dir)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = "Sources/ProjectLibrary/Resources/Cover.bmp"
    let cover = dir.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: cover.deletingLastPathComponent(), withIntermediateDirectories: true)
    let recipe = MediaDocument.image(ImageRecipe(source: .resource(path)))
    let stale = try #require(try SwiftPackageFolder(opening: dir, includingResources: true))
    let bytes = try RGBImage(width: 1, height: 1, pixels: [1, 2, 3]).bmp()
    try bytes.write(to: cover)
    #expect(throws: MediaFailure.invalidResource) { try ProjectMedia(recipe, in: stale) }
    let package = try stale.refreshed(includingResources: true)
    let snapshot = try ProjectMedia(recipe, in: package)
    guard case .image(let model) = snapshot.document else { Issue.record("Wrong medium"); return }
    #expect(try model.render().pixels == [1, 2, 3])
    let replacement = dir.appendingPathComponent("other.bmp")
    try FileManager.default.moveItem(at: cover, to: replacement)
    try FileManager.default.createSymbolicLink(at: cover, withDestinationURL: replacement)
    #expect(throws: ProjectExportError.self) { try ProjectMedia(recipe, in: package) }
    #expect(throws: ProjectExportError.self) { try snapshot.check(in: package) }
}
