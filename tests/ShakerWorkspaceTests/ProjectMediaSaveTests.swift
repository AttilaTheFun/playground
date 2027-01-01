import Foundation
import ShakerMedia
import ShakerWorkspace
import Testing

#if canImport(Darwin) || canImport(Glibc)
private let mediaSource = "Sources/ProjectLibrary/Design.swift"
private let mediaFolder = "Resources/ProjectLibrary"

private func mediaProject(_ document: MediaDocument, run: (URL, SwiftPackageFolder) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".shaker")
    _ = try ProjectTemplate.library.create(at: root)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data(document.swiftSource().utf8).write(to: root.appendingPathComponent(mediaSource))
    let package = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
    try run(root, package)
}

@Test func freezePublishesAReadableImageBeforeTheHostEditsSwift() throws {
    let document = MediaDocument.image(ImageRecipe(effects: [.invert, .rotateRight]))
    try mediaProject(document) { root, package in
        let original = try document.swiftSource()
        let file = root.appendingPathComponent(mediaSource)
        #expect(ProjectMediaSave.destination(for: mediaSource, in: package) == mediaFolder)
        let frozen = try ProjectMediaSave(.freeze, document: document, sourcePath: mediaSource, in: package)
        #expect(frozen.path.hasPrefix(mediaFolder + "/") && frozen.path.hasSuffix(".bmp"))
        #expect(frozen.package.inventory?.resourcePaths.contains(frozen.path) == true)
        #expect(try String(contentsOf: file, encoding: .utf8) == original)
        #expect(frozen.source.contains(frozen.path) && !frozen.source.contains("base64"))
        let image = root.appendingPathComponent(frozen.path)
        let pixels = try Data(contentsOf: image)
        try frozen.snapshot.check(in: frozen.package)
        try Data(frozen.source.utf8).write(to: file)
        let restarted = try package.refreshed()
        let recipe = try #require(try ProjectContent.read(restarted).items(in: mediaSource).first)
        #expect(recipe.isFrozen)
        let archive = try ProjectExport.sourceZIP(restarted)
        let files = try ProjectBundle.files(in: archive)
        #expect(files[frozen.path] == pixels)
        #expect(files[mediaSource] == Data(frozen.source.utf8))
        let reopened = try ProjectMedia(MediaDocument(swiftSource: frozen.source), in: restarted)
        #expect(reopened.document == frozen.snapshot.document)
        let flat = try ProjectMediaSave(.flatten, document: reopened.document, sourcePath: mediaSource, in: restarted)
        #expect(flat.path != frozen.path)
        #expect(flat.source.contains(flat.path) && !flat.source.contains(".invert") && !flat.source.contains("base64"))
        #expect(try Data(contentsOf: root.appendingPathComponent(flat.path)) == pixels)
        // Source Undo and Redo can move between any of these three recipes.
        try Data(original.utf8).write(to: file)
        try flat.snapshot.check(in: flat.package)
        try frozen.snapshot.check(in: flat.package)
        #expect(try Data(contentsOf: image) == pixels)
        #expect(try String(contentsOf: file, encoding: .utf8) == original)
    }
}

@Test func freezeKeepsTheRecordingAndRejectsAChangedInputOrRender() throws {
    let recording = mediaFolder + "/Take.wav"
    let document = MediaDocument.audio(AudioRecipe(source: .resource(recording), effects: [.reverse, .gain(1.5)]))
    try mediaProject(document) { root, initial in
        let file = root.appendingPathComponent(recording)
        let bytes = try PCMBuffer(sampleRate: 8_000, channels: 1, samples: [23, -4, 7, 60]).wav()
        try bytes.write(to: file)
        let package = try initial.refreshed()
        let loaded = try ProjectMedia(document, in: package)
        let frozen = try ProjectMediaSave(.freeze, document: loaded.document, sourcePath: mediaSource, in: package)
        #expect(frozen.snapshot.paths == [recording, frozen.path])
        #expect(frozen.source.contains(recording) && frozen.source.contains(frozen.path))
        #expect(try Data(contentsOf: file) == bytes)
        try frozen.snapshot.check(in: frozen.package)
        let archive = try ProjectBundle.files(in: ProjectExport.sourceZIP(frozen.package))
        #expect(archive[recording] == bytes)
        #expect(archive[frozen.path] != nil)
        let changed = try PCMBuffer(sampleRate: 8_000, channels: 1, samples: [8]).wav()
        try changed.write(to: file)
        #expect(throws: ProjectExportError.self) { try frozen.snapshot.check(in: frozen.package) }
        #expect(throws: ProjectError.conflict) {
            try ProjectMediaSave(.freeze, document: loaded.document, sourcePath: mediaSource, in: frozen.package)
        }
        try bytes.write(to: file)
        try FileManager.default.removeItem(at: root.appendingPathComponent(frozen.path))
        try changed.write(to: root.appendingPathComponent(frozen.path))
        #expect(throws: ProjectExportError.self) { try frozen.snapshot.check(in: frozen.package) }
        #expect(throws: MediaFailure.invalidSource) { try ProjectMedia(frozen.snapshot.document, in: frozen.package) }
    }
}

@Test func importingCopiesTheUnprocessedSourceAndRetainsBothFilesAcrossUndo() throws {
    let initial = MediaDocument.image(ImageRecipe(effects: [.mirror, .invert]))
    try mediaProject(initial) { root, package in
        let source = root.appendingPathComponent(mediaSource)
        let bytes = try ImageInput.initial.render([]).bmp()
        #expect(bytes.count > 64 * 1024)
        let first = try ProjectMediaSave(.importSource(bytes), document: initial, sourcePath: mediaSource, in: package)
        #expect(first.path.hasPrefix(mediaFolder + "/Import-") && first.path.hasSuffix(".bmp"))
        #expect(first.source.utf8.count < 512 && !first.source.contains("base64"))
        #expect(try String(contentsOf: source, encoding: .utf8) == initial.swiftSource())
        let url = root.appendingPathComponent(first.path)
        #expect(try Data(contentsOf: url) == bytes)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o400)
        try Data(first.source.utf8).write(to: source)
        guard case .image(let imported) = first.snapshot.document else { Issue.record("Expected an image"); return }
        #expect(imported.effects == [.mirror, .invert] && !imported.isFrozen)
        #expect(try imported.replacing(effects: []).render().bmp() == bytes)
        let other = try RGBImage(width: 2, height: 1, pixels: [0, 2, 4, 6, 8, 10]).bmp()
        let second = try ProjectMediaSave(.importSource(other), document: first.snapshot.document,
                                          sourcePath: mediaSource, in: first.package.refreshed())
        #expect(first.path != second.path && second.snapshot.paths == [second.path])
        try Data(second.source.utf8).write(to: source)
        let archive = try ProjectBundle.files(in: ProjectExport.sourceZIP(second.package.refreshed()))
        #expect(archive[first.path] == bytes && archive[second.path] == other)
        try Data(first.source.utf8).write(to: source)
        let reopened = try second.package.refreshed()
        try first.snapshot.check(in: reopened)
        try second.snapshot.check(in: reopened)
        let restored = try ProjectMedia(MediaDocument(swiftSource: first.source), in: reopened)
        #expect(restored.document == first.snapshot.document)
    }
}

@Test func importingARecordingRejectsInvalidOrUnwritableInputsBeforePublication() throws {
    let document = MediaDocument.audio(AudioRecipe(effects: [.trim(start: 0.1, end: 0.2), .reverse]))
    try mediaProject(document) { root, package in
        let manager = FileManager.default
        let target = root.appendingPathComponent(mediaFolder)
        let entries = try manager.contentsOfDirectory(atPath: target.path).sorted()
        let short = try PCMBuffer(sampleRate: 8000, channels: 1, samples: [5, 9]).wav()
        #expect(throws: MediaFailure.invalidEffect) {
            try ProjectMediaSave(.importSource(short), document: document, sourcePath: mediaSource, in: package)
        }
        #expect(throws: MediaFailure.invalidAudio) {
            try ProjectMediaSave(.importSource(Data()), document: document, sourcePath: mediaSource, in: package)
        }
        #expect(try manager.contentsOfDirectory(atPath: target.path).sorted() == entries)
        let wav = try PCMBuffer(sampleRate: 8000, channels: 1, samples: Array(0..<100)).wav()
        let recording = try ProjectMediaSave(.importSource(wav), document: document, sourcePath: mediaSource, in: package)
        #expect(recording.path.hasSuffix(".wav"))
        #expect(try Data(contentsOf: root.appendingPathComponent(recording.path)) == wav)
        guard case .audio(let sound) = recording.snapshot.document else { Issue.record("Expected audio"); return }
        #expect(try sound.render().samples == Array((10..<20).reversed()))
        let resources = root.appendingPathComponent("Resources")
        try manager.moveItem(at: resources, to: root.appendingPathComponent("Saved"))
        let noResources = try package.refreshed()
        #expect(ProjectMediaSave.destination(for: mediaSource, in: noResources) == nil)
        #expect(throws: MediaFailure.invalidResource) {
            try ProjectMediaSave(.importSource(wav), document: document, sourcePath: mediaSource, in: noResources)
        }
        #expect(!manager.fileExists(atPath: resources.path))
        #expect(try String(contentsOf: root.appendingPathComponent(mediaSource), encoding: .utf8) == document.swiftSource())
    }
}

@Test func publicationRequiresAGrantedInventoryAndRefusesReplacedDirectories() throws {
    let document = MediaDocument.image(ImageRecipe())
    try mediaProject(document) { root, package in
        let missing = try #require(try SwiftPackageFolder(opening: root))
        #expect(ProjectMediaSave.destination(for: mediaSource, in: missing) == nil)
        #expect(ProjectMediaSave.destination(for: "../Outside.swift", in: package) == nil)
        #expect(throws: MediaFailure.invalidResource) {
            try ProjectMediaSave(.freeze, document: document, sourcePath: mediaSource, in: missing)
        }
        let manager = FileManager.default
        let outside = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: outside, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: outside) }
        let target = root.appendingPathComponent(mediaFolder)
        try manager.moveItem(at: target, to: root.appendingPathComponent("Saved"))
        try manager.createSymbolicLink(at: target, withDestinationURL: outside)
        #expect(throws: ProjectError.unsafeFile) {
            try ProjectMediaSave(.freeze, document: document, sourcePath: mediaSource, in: package)
        }
        #expect(try manager.contentsOfDirectory(atPath: outside.path).isEmpty)
        #expect(try String(contentsOf: root.appendingPathComponent(mediaSource), encoding: .utf8) == document.swiftSource())
    }
}
#endif
