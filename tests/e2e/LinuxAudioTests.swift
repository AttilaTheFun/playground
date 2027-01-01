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
        // Wait for the waveform. Font metrics can shift the whole panel by
        // more than a line. Locate its rows relative to the heading.
        try ui.click(360, ui.label("Chime", 332...390, 412...445),
                     on: "Chime", shows: "Rendered Chime waveform", 70...196, 244...291, action: true)
        let heading = try ui.label("Resynthesis", 55...189, 560...602)
        let analyze = try ui.label("Analyze WAV", 55...179, (heading + 38)...(heading + 66), action: true)
        let cancel = try ui.click(127, analyze, on: "Analyze WAV", shows: "Cancel in WAV panel",
                                  56...114, (analyze + 81)...(analyze + 110), action: true)
        let field = cancel - 60
        ui.click(167, field)
        try ui.type(selected.path)
        // The empty placeholder is light grey. Look for dark text well
        // inside the path, away from the cursor and focus border.
        _ = try ui.label("typed WAV path", 197...319, (field - 11)...(field + 11))
        let open = try ui.label("Open WAV", 120...170, (cancel - 10)...(cancel + 10), action: true)
        // Only the confirmation action extends this far to the right.
        let confirm = try ui.click(140, open, on: "Open WAV", shows: "Confirm WAV",
                                   184...222, (cancel - 24)...(cancel - 3), action: true)
        let apply = try ui.click(195, confirm, on: "Confirm WAV", shows: "Use Synth",
                                 1046...1115, 181...233, action: true)
        try #require(try source.text() == previous)
        try ui.click(1068, apply, on: "Use Synth", expecting: "saved oscillator") {
            try source.text().contains(".synthesized(")
        }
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

        // Start at the bottom so the number of synth controls above Export
        // and the system font size don't determine the click positions.
        ui.scrollDown(420, 722, steps: 14)
        let add = try ui.label("Add Effect", 1037...1123, 596...656, action: true)
        func export() throws -> Int32 {
            let button = try ui.label("Export Swift", 56...152, (add - 208)...(add - 168), action: true)
            let save = try ui.click(99, button, on: "Export Swift", shows: "Save Swift",
                                    124...202, (button + 80)...(button + 112), action: true)
            try ui.click(163, save, on: "Save Swift")
            return save
        }
        let destination = ui.home.appendingPathComponent("Downloads/makeSample.swift")
        let expected = try recipe.swiftFactory(named: "Sample")
        _ = try export()
        try ui.wait("exporting a standalone sound") { (try? destination.text()) == expected }
        let modified = "// Edited after export\n" + expected
        try modified.write(to: destination, atomically: true, encoding: .utf8)
        let save = try export()
        _ = try ui.label("existing file warning", 56...297, (save + 16)...(save + 41))
        #expect(try destination.text() == modified)
        #expect(try source.text() == updated)
        #expect(try Data(contentsOf: resource) == original)
        #expect(try Data(contentsOf: selected) == data)
        #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path).sorted() == ["Chime.wav", "Daybreak.bmp"])
    }
}
