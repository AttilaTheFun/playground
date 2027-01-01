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
                     on: "Chime", shows: "Rendered Chime waveform", 70...196, 218...258, action: true)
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
        try checkAudition(ui)
        try checkKeyboard(ui, apply: apply)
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
        #expect(try recipe.renderInput().wav() == data)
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

    private func checkKeyboard(_ ui: LinuxDesktop, apply: Int32) throws {
        let toggle = try ui.label("Keyboard", 1040...1118, (apply + 30)...(apply + 57), action: true)
        try ui.click(1084, toggle, on: "Keyboard")
        try ui.settled("Tuning the keyboard")

        // Click away from the instrument. If R starts an unintended take,
        // the next R stops it and the chord below cannot be recorded.
        let selected = try ui.label("Selected timbre", 446...527,
                                    (apply + 162)...(apply + 243), action: true)
        ui.click(350, toggle) // blank space in the heading
        try ui.press("r")
        try ui.press("d")
        ui.click(480, selected)

        // Exercise the SDL event path through real overlapping X11 keys.
        // A and W one octave up from middle C must produce two notes.
        try ui.press("5")
        try ui.press("r")
        try ui.press("a", "w")
        try ui.press("r")
        let save = try ui.label("Save Take", 917...992, (apply + 422)...(apply + 503))
        let file = ui.home.appendingPathComponent("Downloads/Take.swift")
        try ui.click(951, save, on: "Swift", expecting: "a playable Swift take") {
            (try? file.text().hasSuffix("]\n")) == true
        }
        let source = try file.text()
        #expect(source.hasPrefix("import ShakerMedia\n\nlet take: [InstrumentPerformance.Note] = ["))
        #expect(source.contains(".init(pitch: 72, start: 0.0, duration: "))
        #expect(source.contains(".init(pitch: 73, start: "))
        #expect(source.components(separatedBy: ".init(").count == 3)
        try ui.click(1084, toggle, on: "Waveform")
    }

    private func checkAudition(_ ui: LinuxDesktop) throws {
        let compact = try ui.label("Compact selection", 68...84, 409...481, action: true)
        let original = compact - 47
        // The selected result is right-aligned. Read the ink of 100.00%
        // as four identical zeros around a decimal point, then a wider %.
        // Check the saved input sample for sample independently above.
        let ink = try ui.inkColumns(960...1118, (compact - 10)...(compact + 10), ink: 160)
        let marks = ink.split(separator: 0)
        try #require(marks.count >= 8, "Expected a percentage and match label")
        let zero = marks[1]
        try #require(marks[0] != zero && marks[2] == zero && marks[4] == zero && marks[5] == zero,
                     "Expected four repeated zeros in 100.00%")
        try #require(marks[3].count < zero.count && marks[6].count > zero.count,
                     "Expected a decimal point and percent sign")

        let wave = try ui.label("Input waveform", 90...320, (compact + 42)...(compact + 144), action: true)
        let play = try ui.label("Play", 205...255, (wave + 72)...(wave + 116))
        ui.drag(310, wave, to: 791, wave)
        try ui.settled("loop selection")
        // Sample two points above the peaks. The paused playhead can
        // obscure either of them, but cannot cover both.
        func selectionTint() throws -> Bool {
            try max(ui.pixel(360, wave - 39).red, ui.pixel(690, wave - 39).red) < 220
        }
        try #require(try selectionTint())
        func playhead() throws -> Int? {
            try ui.inkColumns(308...793, (wave - 35)...(wave - 28)).firstIndex { $0 > 3 }
        }
        // At 0.85 s for the whole file, this selection lasts about 0.38 s.
        // Observe both forward motion and a wrap on each active version.
        func playback(_ name: String) throws {
            var previous: Int?
            var advanced = false, wrapped = false
            try ui.wait("playhead advancing and looping on \(name)", seconds: 6) {
                guard let next = try playhead() else { return false }
                if let previous {
                    if next > previous + 10 { advanced = true }
                    if next < previous - 10 { wrapped = true }
                }
                previous = next
                return advanced && wrapped
            }
        }
        ui.click(230, play)
        try playback("Compact")
        for (name, row) in [("Original", original), ("Compact", compact)] {
            ui.click(122, row)
            _ = try ui.label("Selected \(name)", 68...84, (row - 10)...(row + 10), action: true)
            try playback(name)
        }
        try ui.click(230, play, on: "Pause")
        let stopped = try #require(try playhead())
        try ui.click(950, play, on: "Clear loop")
        try #require(try !selectionTint())
        try #require(try playhead() == stopped)
    }
}
