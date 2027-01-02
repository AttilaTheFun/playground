import Foundation
import Testing

@Suite(.serialized)
struct LinuxMediaTests {
    @Test func imageCropAndMediaHistory() throws {
        try LinuxDesktop.run(checkCropAndHistory)
    }

    @Test func designWorkshopSavesExportsAndReopens() throws {
        try LinuxDesktop.run(checkDesignWorkshop)
    }

    @Test func wavAnalysisEditsOnlySwift() throws {
        try LinuxDesktop.run(checkAudioAnalysis)
    }

    @Test func editExchangeAndRestoreSlides() throws {
        try LinuxDesktop.run(checkPresentation)
    }

    @Test func writeAndReloadWord() throws {
        try LinuxDesktop.run(checkDocument)
    }

    @Test func recalculateAndReloadExcel() throws {
        try LinuxDesktop.run(checkSpreadsheet)
    }

    private func checkCropAndHistory(_ ui: LinuxDesktop) throws {
        let project = try ArtFixture(home: ui.home)
        let source = try project.image.text()
        let original = try Data(contentsOf: project.bitmap)

        func fitted() throws -> Bool {
            guard try ui.quadrants() == [4, 2, 1, 6] else { return false }
            for x: Int32 in [165, 1015] {
                let (r, g, b) = try ui.pixel(x, 350)
                if max(r, g, b) - min(r, g, b) >= 12 { return false }
            }
            return true
        }

        try ui.open(project.root)
        try ui.click(360, ui.label("Cover", 332...390, 412...445),
                     on: "Cover", expecting: "the fitted four-color preview", fitted)
        // The image picker has its own row. Reveal the effect stack and find
        // its first action relative to the header, below the Import button.
        ui.scrollDown(850, 736, steps: 2)
        let header = try ui.label("Add Effect", 1037...1058, 630...789, action: true)
        let crop = try ui.label("Existing crop", 55...201, (header + 16)...(header + 46), action: true)
        try ui.click(116, crop,
                     on: "Existing crop", shows: "Apply Crop", 1030...1124, 182...222, action: true)
        // The controls above the canvas use system text metrics. Find the
        // top of the fixture's red quadrant. The 480 × 288 image fits into
        // 500 × 300 points, so these offsets select the same source pixels.
        var top: Int32 = 0
        try ui.wait("the crop canvas") {
            for y: Int32 in 210...246 {
                let color = try ui.pixel(400, y)
                if color.red > 75 && color.green < 40 && color.blue < 40 {
                    top = y
                    return true
                }
            }
            return false
        }
        ui.drag(373, top + 28, to: 486, top + 48)
        try #require(try project.image.text() == source, "The draft was saved before Apply Crop")
        // A click in the empty space beneath the crop fields must not dismiss
        // the editor or drop the pending rectangle.
        ui.click(116, 778)
        _ = try ui.label("Apply Crop after clicking empty space", 1030...1124, 182...222, action: true)
        try ui.press("Escape")
        _ = try ui.label("Apply Crop after Escape", 1030...1124, 182...222, action: true)
        try #require(try project.image.text() == source)
        let edited = source.replacingOccurrences(
            of: "32, y: 27, width: 416, height: 234", with: "140, y: 46, width: 308, height: 215")
        try ui.click(1063, 199, on: "Apply Crop", expecting: "the edited crop with contrast preserved") {
            try project.image.text() == edited
        }
        for (x, text) in [(1023, source), (1094, edited), (1023, source)] {
            ui.click(Int32(x), 152)
            try ui.wait("crop undo or redo") { try project.image.text() == text }
        }
        // Dismissing the crop sheet can preserve the scroll used to reach
        // the effect stack. Restore the viewport before sampling fixed pixels.
        ui.scrollUp(850, 736, steps: 3)
        try ui.wait("the restored preview", until: fitted)
        try #require(try Data(contentsOf: project.bitmap) == original)

        print("Verified fitted pixels, crop draft, Apply, Undo, Redo, Undo and the immutable original.")

        // In Compare, the original is on the left. At the same position on
        // the right, the red quadrant is black in Ink and red in Color.
        let trace = try ui.label("Live Trace", 130...211, 560...605, action: true)
        try ui.click(162, trace, on: "Live Trace", expecting: "original and ink previews") {
            try ui.pixel(225, 323).red > 200 && ui.pixel(780, 323).red < 10
        }
        try ui.click(855, ui.label("Color", 832...892, 568...605), on: "Color", expecting: "color preview") {
            try ui.pixel(780, 323).red > 200 && ui.pixel(1050, 465).blue < 40
        }
        try #require(try project.image.text() == source)
        ui.scrollDown(888, 504, steps: 5)
        let apply = try ui.label("Apply", 1080...1124, 719...778, action: true)
        try ui.click(1096, apply, on: "Apply", expecting: "a live color trace after the crop") {
            let text = try project.image.text()
            return text.contains(".contrast(1.03),") && text.contains(".trace(TraceSettings(") && text.contains("colors: 8,")
        }
        try ui.click(1024, 151, on: "Undo", expecting: "the original recipe and its preview") {
            try project.image.text() == source && fitted()
        }
        try #require(try Data(contentsOf: project.bitmap) == original)

        try ui.backToProject()
        try ui.click(382, 488, on: "New Media", shows: "Cancel on the New Media sheet",
                     798...864, 350...389, action: true)
        ui.click(426, 490)
        try ui.type("dawn")
        let created = project.image.deletingLastPathComponent().appendingPathComponent("dawn.swift")
        try ui.click(833, 530, on: "Create", expecting: "a saved gradient") {
            (try? created.text().contains("source: .gradient(")) == true
        }
        let recipe = try created.text()
        try ui.wait("the opened gradient") {
            let corner = try ui.pixel(840, 510)
            return try ui.pixel(335, 205).red < 65 && corner.red > 190 && corner.blue < 135
        }
        ui.click(1011, 707) // Swap ends
        try ui.wait("swapped colors") { try created.text() != recipe }
        ui.click(1024, 151)
        try ui.wait("undo in the newly created file") { try created.text() == recipe }

        func renders() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(
                at: project.bitmap.deletingLastPathComponent(), includingPropertiesForKeys: nil
            ).filter { $0.lastPathComponent.hasPrefix("Render-") && $0.pathExtension == "bmp" }
        }

        ui.click(80, 621) // Freeze
        try ui.wait("the frozen reference") { try created.text().contains("frozen: .resource(") }
        let frozen = try created.text()
        let images = try renders()
        try #require(images.count == 1)
        try #require(frozen.contains(images[0].lastPathComponent) && frozen.contains(".gradient("))
        let rendered = try Data(contentsOf: images[0])
        try #require(rendered.starts(with: "BM".utf8) && rendered.count >= 26)
        let dimensions = rendered.withUnsafeBytes { bytes in
            [18, 22].map { Int32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0, as: Int32.self)) }
        }
        #expect(dimensions == [320, 200])
        for (x, text) in [(1024, recipe), (1094, frozen)] {
            ui.click(Int32(x), 151)
            try ui.wait("undo or redo of Freeze") { try created.text() == text }
        }
        // Redo writes the file before the preview has rendered. Flatten
        // first appears at the top, then moves below that preview.
        func prompt(at row: Int32) throws -> Int32 {
            try ui.click(171, row, on: "Flatten", shows: "Cancel beside the destructive action",
                         55...114, 604...635, action: true)
        }
        let row = try ui.label("Flatten below the restored preview", 143...211, 571...605, action: true)
        let cancel = try prompt(at: row)
        let restored = try ui.click(80, cancel, on: "Cancel", shows: "Flatten below the preview",
                                    143...211, 571...605, action: true)
        try #require(try created.text() == frozen)
        try #require(try renders() == images)
        let confirm = try prompt(at: restored)
        try ui.click(150, confirm, on: "Confirm", expecting: "the flattened source") {
            try created.text().contains("source: .resource(")
        }
        let flat = try created.text(), outputs = try renders()
        try #require(!flat.contains(".gradient(") && flat.contains("frozen: nil"))
        try #require(outputs.count == 2)
        try #require(outputs.contains { flat.contains($0.lastPathComponent) && !frozen.contains($0.lastPathComponent) })
        for text in [frozen, recipe] {
            ui.click(1024, 151)
            try ui.wait("undo of Flatten then Freeze") { try created.text() == text }
        }
        print("Created a gradient, swapped colors, froze and flattened the image, then undid both edits.")
        #expect(try project.image.text() == source)
        #expect(try Data(contentsOf: project.bitmap) == original)
        #expect(try Set(renders()) == Set(outputs))
        for output in outputs {
            #expect(try Data(contentsOf: output) == rendered)
        }
    }
}
