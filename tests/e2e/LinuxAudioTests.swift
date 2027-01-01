import Foundation
import ShakerMedia
import ShakerWorkspace
import Testing

extension LinuxMediaTests {
    /// The panel receives only a user-entered path to a test-owned file.
    /// Check the actual package on disk, including its old WAV after Redo.
    func checkAudioAnalysis(_ ui: LinuxDesktop) throws {
        let root = ui.home.appendingPathComponent("album.shaker")
        _ = try ProjectTemplate.albumWithSource.create(at: root)
        let source = root.appendingPathComponent("Sources/CreativeAlbum/Chime.swift")
        let assets = root.appendingPathComponent("Resources/CreativeAlbum")
        let resource = assets.appendingPathComponent("Chime.wav")
        let previous = try source.text()
        let original = try Data(contentsOf: resource)
        let selected = ui.home.appendingPathComponent("probe.wav")
        let data = try AudioInput.tone(frequency: 325.4, duration: 0.85, wave: .sine).render([]).wav()
        try data.write(to: selected)

        try ui.open(root)
        ui.click(360, try ui.label("Chime", 332...390, 412...445))
        // While Chime renders, Analyze Current Input fills the band that
        // Analyze WAV will occupy. Wait for the waveform to settle the layout.
        _ = try ui.label("Rendered Chime waveform", 70...196, 244...291, action: true)
        ui.click(127, try ui.label("Analyze WAV", 55...179, 615...641, action: true))
        _ = try ui.label("Cancel in WAV panel", 56...114, 710...738, action: true)
        ui.click(167, 664)
        try ui.type(selected.path)
        ui.click(140, try ui.label("Open WAV", 120...170, 711...738, action: true))
        ui.click(160, try ui.label("Confirm WAV", 121...215, 696...719, action: true))
        let apply = try ui.label("Use Synth", 1046...1115, 181...233, action: true)
        try #require(try source.text() == previous)
        ui.click(1068, apply)
        try ui.wait("saved oscillator") { try source.text().contains(".synthesized(") }
        let updated = try source.text()
        guard case .audio(let recipe) = try MediaDocument(swiftSource: updated),
              case .synthesized(let sound) = recipe.source else {
            Issue.record("The Analyze WAV action must save a synthesized source")
            return
        }
        let tone = try #require(sound.partials.first)
        #expect(sound.partials.count == 1 && abs(tone.frequency - 325.4) < 0.03)
        #expect(recipe.effects == [.gain(0.8), .fadeOut(0.55)])
        #expect(!updated.contains("base64") && !updated.contains("probe.wav"))
        ui.click(1022, 151) // Undo
        try ui.wait("restoring the exact resource reference") { try source.text() == previous }
        ui.click(1097, 151) // Redo
        try ui.wait("restoring the synth") { try source.text() == updated }

        ui.scrollDown(420, 722, steps: 6)
        func export() throws {
            ui.click(99, try ui.label("Export Swift", 56...152, 578...637, action: true))
            ui.click(163, try ui.label("Save Swift", 124...202, 670...733, action: true))
        }
        let destination = ui.home.appendingPathComponent("Downloads/makeSample.swift")
        let expected = try recipe.swiftFactory(named: "Sample")
        try export()
        try ui.wait("exporting a standalone sound") { (try? destination.text()) == expected }
        let modified = "// Edited after export\n" + expected
        try modified.write(to: destination, atomically: true, encoding: .utf8)
        try export()
        _ = try ui.label("existing file warning", 56...297, 723...747)
        #expect(try destination.text() == modified)
        #expect(try source.text() == updated)
        #expect(try Data(contentsOf: resource) == original)
        #expect(try Data(contentsOf: selected) == data)
        #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path).sorted() == ["Chime.wav", "Daybreak.bmp"])
    }
}
