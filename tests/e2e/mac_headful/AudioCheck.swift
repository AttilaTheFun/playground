import AppKit
import Foundation
import IsomerHeadless
import ShakerMedia
import ShakerWorkspace
import XCTest

/// Check the actual Mac editor and autosaved document using the same
/// isolated profile as the navigation test. No access to user recordings.
@MainActor enum AudioCheck {
    private enum Failure: Error { case didNotSave, wrongRecipe, wrongWindow }

    static func exercise(_ app: HeadlessApp, open: () throws -> Void) async throws {
        let runner = Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath()
        let album = runner.appendingPathComponent("Audio.shaker", isDirectory: true)
        _ = try ProjectTemplate.albumWithSource.create(at: album)
        let path = "Sources/CreativeAlbum/Chime.swift"
        let file = album.appendingPathComponent(path)
        let assets = album.appendingPathComponent("Resources/CreativeAlbum")
        let wav = assets.appendingPathComponent("Chime.wav")
        let original = try String(contentsOf: file, encoding: .utf8)
        let input = try Data(contentsOf: wav)
        let files = try FileManager.default.contentsOfDirectory(atPath: assets.path).sorted()

        func saved(_ matches: (String) -> Bool) async throws -> String {
            let deadline = ContinuousClock.now + .seconds(12)
            repeat {
                let text = try String(contentsOf: file, encoding: .utf8)
                if matches(text) { return text }
                try await Task.sleep(for: .milliseconds(80))
            } while ContinuousClock.now < deadline
            throw Failure.didNotSave
        }

        try open()
        let item = "content-\(path.utf8.count):\(path):Shaker.AudioEditor:media"
        try await app.visible(item)
        try await app.click(item)
        try await app.visible("audio-analyze-input")
        guard let window = NSApp.keyWindow, window.title == "Chime" else { throw Failure.wrongWindow }

        try await app.click("audio-analyze-input")
        try await app.visible("audio-use-synth")
        try await app.click("audio-cancel-analysis")
        try await app.visible("audio-analyze-input")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), original)
        try await app.click("audio-analyze-input")
        try await app.visible("audio-use-synth")
        try await app.click("audio-use-synth")
        let updated = try await saved { $0.contains(".synthesized(") }
        guard case .audio(let recipe) = try MediaDocument(swiftSource: updated),
              case .synthesized(let sound) = recipe.source else { throw Failure.wrongRecipe }
        let tone = try XCTUnwrap(sound.partials.first)
        XCTAssertEqual(tone.frequency, 660, accuracy: 0.05)
        XCTAssertEqual(recipe.effects, [.gain(0.8), .fadeOut(0.55)])
        XCTAssertTrue(recipe.resourcePaths.isEmpty)
        XCTAssertFalse(updated.contains("base64"))
        try await app.visible("Transpose (semitones)")
        try await app.click("audio-export-swift")
        try await app.visible("audio-save-swift")
        try await app.click("Cancel")
        try await app.visible("audio-export-swift")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), updated)
        try await app.click("Undo")
        _ = try await saved { $0 == original }
        try await app.click("Redo")
        _ = try await saved { $0 == updated }
        XCTAssertEqual(try Data(contentsOf: wav), input)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: assets.path).sorted(), files)
        window.close()
        print("Audio analysis, Cancel, Use Synth, function export controls, Undo, Redo and immutable WAV passed.")
    }
}
