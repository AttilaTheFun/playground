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

    func checkSpreadsheet(_ ui: LinuxDesktop) throws {
        let root = try ProjectTemplate.spreadsheet.create(at: ui.home.appendingPathComponent("budget.shaker"))
        let source = root.appendingPathComponent("Sources/Sheets/Workbook.swift")
        let original = try source.text()
        let starter = try Spreadsheet(swiftSource: original)
        var quantity = try #require(starter.sheets.first?.cell(at: "B2"))
        quantity.content = .number(60)
        let updated = try starter.setting(quantity, in: 0)
        let edited = try updated.swiftSource()

        try ui.open(root)
        let quantityRow = try ui.openWorkbook()
        let field = try ui.click(208, quantityRow, on: "Quantity B2", shows: "Formula bar", 140...186, 226...254)
        ui.click(188, field)
        try ui.press("Control_L", "a")
        try ui.type("60")
        let apply = try ui.label("Apply B2", 1060...1129, 221...260, action: true)
        try #require(try source.text() == original)
        try ui.click(1094, apply, on: "Apply", expecting: "B2 changed without replacing the formulas") {
            try source.text() == edited
        }

        try ui.backToProject()
        _ = try ui.openWorkbook()
        _ = try ui.label("Recalculated C5", 260...320, 418...443)
        let files = try ui.label("Files", 281...335, 182...216)
        let export = try ui.click(305, files, on: "Files", shows: "Export Excel", 871...999, 511...565, action: true)
        let excel = ui.home.appendingPathComponent("Downloads/Workbook.xlsx")
        let bytes = try updated.xlsx()
        try ui.click(927, export, on: "Export Excel", expecting: "editable Excel workbook") {
            (try? Data(contentsOf: excel)) == bytes
        }
        try #require(try Spreadsheet.importingExcel(Data(contentsOf: excel)) == updated)
        // The two delimited export buttons sit at the end of a scroll view.
        ui.scrollDown(914, 662, steps: 10)
        ui.click(920, try ui.label("Export CSV", 871...992, 658...708, action: true))
        let csv = ui.home.appendingPathComponent("Downloads/Sheet.csv")
        let totals = Data("Item,Qty,Cost\r\nPaper,60,21\r\nInk,3,24\r\nTubes,8,20\r\nTotal,,65\r\n".utf8)
        try ui.wait("formula results as CSV") { (try? Data(contentsOf: csv)) == totals }
        ui.scrollUp(914, 662, steps: 10)

        ui.click(1023, 151)
        try ui.wait("undo quantity") { try source.text() == original }
        try ui.openOfficeFile(excel, from: "Import Excel", at: 923, 871...1018, 305...349)
        let replace = try ui.label("Replace Workbook", 874...1049, 369...423, action: true)
        try #require(try source.text() == original)
        ui.click(943, replace)
        try ui.checkReplacement(of: source, original: original, edited: edited)
        #expect(try Data(contentsOf: excel) == bytes)
    }
}

private extension LinuxDesktop {
    func openLetter() throws -> Int32 {
        try click(365, label("Letter", 332...404, 412...445), on: "Letter",
                  shows: "Write on Page", 756...885, 447...488, action: true)
    }

    func openWorkbook() throws -> Int32 {
        try click(365, label("Workbook", 332...443, 412...445), on: "Workbook",
                  shows: "Quantity B2", 185...225, 325...353)
    }

    func checkReplacement(of source: URL, original: String, edited: String) throws {
        try wait("replace " + source.lastPathComponent) { try source.text() == edited }
        click(1023, 151)
        try wait("undo import") { try source.text() == original }
        click(1095, 151)
        try wait("redo import") { try source.text() == edited }
    }
}
