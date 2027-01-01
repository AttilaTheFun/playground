import Foundation
import ShakerMedia
import ShakerWorkspace
import Testing

extension LinuxMediaTests {
    func checkDocument(_ ui: LinuxDesktop) throws {
        let root = try ProjectTemplate.document.create(at: ui.home.appendingPathComponent("notes.shaker"))
        let source = root.appendingPathComponent("Sources/Writing/Letter.swift")
        let original = try source.text()
        let edited = original.replacingOccurrences(of: "FIELD NOTES     /     JUNE", with: "garden")
        let document = try Document(swiftSource: edited)

        try ui.open(root)
        let write = try ui.openLetter()
        // A wrapped run used to lose everything after “The night” and
        // “At dusk, the garden”. Check the last words on the paper itself.
        _ = try ui.label("end of the title", 357...398, 284...313)
        // Small italic glyphs are antialiased even in their darkest strokes.
        _ = try ui.label("end of the italic run before the plain text", 363...390, 316...332, ink: 135)
        let apply = try ui.click(808, write, on: "Write on Page", shows: "Apply paragraph",
                                 1060...1128, 183...218, action: true)
        ui.click(405, try ui.label("On-page heading", 234...442, 267...298))
        try ui.press("Control_L", "a")
        try ui.type("garden")
        try #require(try source.text() == original)
        try ui.click(1092, apply, on: "Apply", expecting: "one saved paragraph preserving the heading style") {
            try source.text() == edited
        }

        try ui.backToProject()
        _ = try ui.openLetter()
        _ = try ui.label("reopened title", 357...398, 284...313)
        // A lost fit on reopen clipped the initial T and pushed “garden”
        // past its printed extent into the blank space on the right.
        try ui.wait("reopened title fits its original line") {
            for x: Int32 in [404, 407, 410, 413] {
                for y: Int32 in [294, 297, 300, 303, 306, 309] {
                    if try ui.pixel(x, y).green < 140 { return false }
                }
            }
            return true
        }
        let save = try ui.click(306, 201, on: "Files", shows: "Export PDF", 754...869, 445...505, action: true)
        let pdf = try document.pdf()
        try ui.click(806, save, on: "Export PDF", expecting: "document PDF") {
            (try? Data(contentsOf: ui.home.appendingPathComponent("Downloads/Document.pdf"))) == pdf
        }
        let export = try ui.label("Export Word", 754...880, 373...427, action: true)
        let word = ui.home.appendingPathComponent("Downloads/Document.docx")
        let bytes = try document.docx()
        try ui.click(806, export, on: "Export Word", expecting: "editable Word file") {
            (try? Data(contentsOf: word)) == bytes
        }
        try #require(try Document.importingWord(Data(contentsOf: word)).document == document)

        ui.click(1023, 151)
        try ui.wait("undo paragraph") { try source.text() == original }
        try ui.openOfficeFile(word, from: "Import Word", at: 808, 756...893, 251...296)
        let replace = try ui.label("Replace Document", 763...932, 364...411, action: true)
        try #require(try source.text() == original)
        ui.click(826, replace)
        try ui.checkReplacement(of: source, original: original, edited: edited)
        #expect(try Data(contentsOf: word) == bytes)
    }
}

private extension LinuxDesktop {
    func openLetter() throws -> Int32 {
        try click(365, label("Letter", 332...404, 412...445), on: "Letter",
                  shows: "Write on Page", 756...885, 447...488, action: true)
    }

    func checkReplacement(of source: URL, original: String, edited: String) throws {
        try wait("replace " + source.lastPathComponent) { try source.text() == edited }
        click(1023, 151)
        try wait("undo import") { try source.text() == original }
        click(1095, 151)
        try wait("redo import") { try source.text() == edited }
    }
}
