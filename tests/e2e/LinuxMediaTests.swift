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
        ui.click(390, 427) // Cover in Content
        try ui.wait("the fitted four-color preview", until: fitted)
        ui.click(116, 778) // Re-edit the crop before contrast
        ui.drag(373, 250, to: 486, 270)
        try #require(try project.image.text() == source, "The draft was saved before Apply Crop")
        ui.click(1063, 199)
        let edited = source.replacingOccurrences(
            of: "32, y: 27, width: 416, height: 234", with: "140, y: 46, width: 308, height: 215")
        try ui.wait("the edited crop with contrast preserved") { try project.image.text() == edited }
        for (x, text) in [(1023, source), (1094, edited), (1023, source)] {
            ui.click(Int32(x), 152)
            try ui.wait("crop undo or redo") { try project.image.text() == text }
        }
        try ui.wait("the restored preview", until: fitted)
        try #require(try Data(contentsOf: project.bitmap) == original)

        print("Verified fitted pixels, crop draft, Apply, Undo, Redo, Undo and the immutable original.")

        ui.click(90, 108) // Back to Project
        Thread.sleep(forTimeInterval: 0.5)
        ui.click(382, 488) // New Media
        Thread.sleep(forTimeInterval: 0.5)
        ui.click(426, 490)
        try ui.type("dawn")
        ui.click(833, 530) // Create
        let created = project.image.deletingLastPathComponent().appendingPathComponent("dawn.swift")
        try ui.wait("a saved gradient") { (try? created.text().contains("source: .gradient(")) == true }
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
        ui.click(171, 585) // Flatten
        ui.click(80, 615) // Cancel
        try #require(try created.text() == frozen)
        try #require(try renders() == images)
        ui.click(171, 585)
        ui.click(150, 615) // Confirm
        try ui.wait("the flattened source") { try created.text().contains("source: .resource(") }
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
