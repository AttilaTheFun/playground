import Foundation
import Glibc
import ShakerMedia
import Testing

@Test func reviewingWAVKeepsTheSelectedBytes() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("Voice memo.WAV")
    let sound = try PCMBuffer(sampleRate: 8000, channels: 2, samples: [0, 0, 0, 0])
    let original = sound.wav()
    try original.write(to: url)
    let choice = try LinuxWAVSelection(path: url.path)
    #expect(choice.name == "Voice memo.WAV")
    #expect(choice.sampleRate == sound.sampleRate)
    #expect(choice.channels == sound.channels)
    #expect(choice.duration == sound.duration)
    #expect(try Data(contentsOf: url) == original)
    try Data("invalid".utf8).write(to: url)
    #expect(choice.data == original)
    #expect(throws: MediaFailure.invalidAudio) { try LinuxWAVSelection(path: url.path) }
}

@Test func reviewingWAVRejectsInvalidPathsAndOversizedFiles() throws {
    typealias Failure = LinuxWAVSelection.Failure
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let file = folder.appendingPathComponent("large.wav")
    let link = folder.appendingPathComponent("link.wav")
    let pipe = folder.appendingPathComponent("pipe.wav")
    #expect(throws: Failure.path) { try LinuxWAVSelection(path: "clip.wav") }
    #expect(throws: Failure.path) { try LinuxWAVSelection(path: file.path + "\0.wav") }
    #expect(throws: Failure.unreadable) { try LinuxWAVSelection(path: file.path) }
    #expect(throws: Failure.unreadable) { try LinuxWAVSelection(path: folder.path) }
    try Data(count: MediaDocument.resourceByteLimit + 1).write(to: file)
    #expect(throws: Failure.tooLarge) { try LinuxWAVSelection(path: file.path) }
    try files.createSymbolicLink(at: link, withDestinationURL: file)
    #expect(throws: Failure.unreadable) { try LinuxWAVSelection(path: link.path) }
    try #require(mkfifo(pipe.path, 0o600) == 0)
    #expect(throws: Failure.unreadable) { try LinuxWAVSelection(path: pipe.path) }
}
