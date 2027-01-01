import Foundation
import ShakerMedia
import Testing

@Test func spreadsheetExplicitNumberConversionProtectsIdentifiersAndNeverActivatesText() throws {
    let samples = ["0", "123456789012345", "-0.3", "+12", " .5 ", "2e-3"]
    let text = ["001", "-03", "+0099", "1234567890123456", "=1+2", "+44 20", "false", "'1", "", "1e-500", "1e500"]
    #expect(samples.map { SheetCell.Content.text($0).convertibleNumber } == [0, 123456789012345, -0.3, 12, 0.5, 0.002])
    for label in text {
        #expect(SheetCell.Content.text(label).convertibleNumber == nil)
    }
    #expect(SheetCell.Content.formula("=3").convertibleNumber == nil)
    #expect(SheetCell.Content.number(4).convertibleNumber == nil)
}

@Test func spreadsheetInternalPasteKeepsTypesOnlyForUnchangedClipboardText() throws {
    let model = Spreadsheet(sheets: [Worksheet(name: "Data", cells: [
        SheetCell("A1", .number(3)), SheetCell("B1", .text("+44 20")), SheetCell("C1", .text("=1+2")),
        SheetCell("D1", .boolean(true)), SheetCell("E1", .formula("=A1*2")), SheetCell("F1", .error("#N/A")),
        SheetCell("G1", .number(45_292), style: .init(format: .date)), SheetCell("H2", .text("Clear")),
    ])])
    let copy = try model.calculated().copied(sheet: 0, rows: [1], columns: 1...8)
    #expect(copy.text == "3\t'+44 20\t'=1+2\tTRUE\t6\t#N/A\t2024-01-01\t\r\n")
    for tsv in [copy.text, copy.text.replacingOccurrences(of: "\r\n", with: "\n")] {
        let paste = try model.pasting(tsv, at: "A2", in: 0, matching: copy)
        let page = paste.sheets[0]
        for column in ["A", "B", "C", "D", "F", "G"] {
            #expect(page.cell(at: column + "1")?.content == page.cell(at: column + "2")?.content)
        }
        #expect(page.cell(at: "E2")?.content == .number(6))
        #expect(page.cell(at: "G2")?.style.format == .date)
        #expect(page.cell(at: "H2") == nil)
    }
    let other = try model.pasting("3\t=1+1", at: "A2", in: 0, matching: copy)
    #expect(other.sheets[0].cell(at: "A2")?.content == .text("3"))
    #expect(other.sheets[0].cell(at: "B2")?.content == .text("=1+1"))
    #expect(throws: SpreadsheetFailure.address) { try model.pasting(copy.text, at: "IV1", in: 0, matching: copy) }
    #expect(try Spreadsheet(swiftSource: other.swiftSource()) == other)
}

@Test func spreadsheetISODateTextInExportsAndClipboard() throws {
    for date1904 in [false, true] {
        let day = date1904 ? 43_830 : 45_292
        let model = Spreadsheet(sheets: [Worksheet(name: "Times", cells: [
            SheetCell("A1", .number(Double(day)), style: .init(format: .date)),
            SheetCell("B1", .number(0.5), style: .init(format: .time)),
            SheetCell("C1", .formula("=A1+B1"), style: .init(format: .dateTime)),
            SheetCell("D1", .number(0.1 + 0.2), style: .init(format: .currency)),
        ])], date1904: date1904)
        let csv = "2024-01-01,12:00:00,2024-01-01T12:00:00,0.30000000000000004\r\n"
        let tsv = csv.replacingOccurrences(of: ",", with: "\t")
        #expect(try model.delimited(sheet: 0) == Data(csv.utf8))
        #expect(try model.delimited(sheet: 0, delimiter: "\t") == Data(tsv.utf8))
        #expect(try model.calculated().tsv(sheet: 0, rows: [1], columns: 1...4) == tsv)
    }
}

@Test func spreadsheetRowEditRefusalIdentifiesFormula() throws {
    let book = Spreadsheet(sheets: [
        Worksheet(name: "Sales"), Worksheet(name: "Forecast", cells: [
            SheetCell("G17", .formula("=[Other]Sales!B1"))
        ])
    ])
    do {
        _ = try book.insertingRow(1, in: 0)
        Issue.record("The external formula cannot be moved safely")
    } catch {
        #expect(error.localizedDescription.contains("Forecast!G17"))
    }
}

@Test func spreadsheetLiteralCSVPreservesUnicodeAndRows() throws {
    let csv = "001,1234567890123456789,1-2,=A1,TRUE\r\n\"Hi,\"\"there\"\"\",\"🐢\r\n河\",,\"\",+10\r\n"
    let book = try Spreadsheet.importingDelimited(Data(("\u{feff}" + csv).utf8))
    let first = book.sheets[0]
    #expect(first.cells.prefix(5).map(\.content) == ["001", "1234567890123456789", "1-2", "=A1", "TRUE"].map(SheetCell.Content.text))
    #expect(first.cell(at: "B2")?.content == .text("🐢\r\n河"))
    #expect(first.cell(at: "C2") == nil)
    #expect(first.cell(at: "D2")?.content == .text(""))
    #expect(book.needsTextProtection(sheet: 0))
    #expect(try book.delimited(sheet: 0, protectText: false) == Data(csv.utf8))
    let tsv = try book.delimited(sheet: 0, delimiter: "\t", protectText: false)
    #expect(try Spreadsheet.importingDelimited(tsv, delimiter: "\t") == book)
}

@Test func spreadsheetCSVProtectsFormulaResultsAndLeadingWhitespaceOnlyWhenRequested() throws {
    let book = Spreadsheet(sheets: [Worksheet(name: "Data", cells: [
        SheetCell("A1", .formula("=\"=2+3\"")), SheetCell("B1", .text("  @x")),
        SheetCell("C1", .text("＋4")), SheetCell("D1", .number(-42)),
        SheetCell("E1", .text("\twords")), SheetCell("F1", .formula("=4+5")),
    ])])
    #expect(book.needsTextProtection(sheet: 0))
    #expect(try book.delimited(sheet: 0) == Data("'=2+3,'  @x,'＋4,-42,'\twords,9\r\n".utf8))
    #expect(try book.delimited(sheet: 0, protectText: false) == Data("=2+3,  @x,＋4,-42,\twords,9\r\n".utf8))
    #expect(!Spreadsheet.starter.needsTextProtection(sheet: 0))
}

@Test func spreadsheetCSVRejectsMalformedOrOversizedContent() throws {
    for input in ["a,\"b", "\"a\"b", "a\"b", String(repeating: ",", count: 256), String(repeating: "\n", count: 10_001)] {
        #expect(throws: (any Error).self) { try Spreadsheet.importingDelimited(Data(input.utf8)) }
    }
    #expect(throws: SpreadsheetFileFailure.delimited) { try Spreadsheet.importingDelimited(Data([255])) }
    #expect(throws: SpreadsheetFileFailure.delimited) { try Spreadsheet().delimited(sheet: 0, delimiter: ";") }
}

@Test func spreadsheetTSVPasteIsAtomicAndKeepsStyles() throws {
    let initial = Spreadsheet.starter
    let book = try initial.pasting("=1+2\t\n0\t\"line\nbreak\"", at: "B2", in: 0)
    #expect(book.sheets[0].cell(at: "B2")?.content == .text("=1+2"))
    #expect(book.sheets[0].cell(at: "C2")?.content == .blank)
    #expect(book.sheets[0].cell(at: "C2")?.style == initial.sheets[0].cell(at: "C2")?.style)
    #expect(book.sheets[0].cell(at: "C3")?.content == .text("line\nbreak"))
    let edited = try initial.pasting("=1+2\t4", at: "B2", in: 0, literal: false)
    #expect(try edited.calculated().value(sheet: 0, address: "B2") == .number(3))
    #expect(throws: SpreadsheetFailure.address) { try book.pasting("a\tb", at: "IV1", in: 0) }
    #expect(throws: SpreadsheetFailure.cellCount) {
        try book.pasting(String(repeating: "a\tb\tc\n", count: 7000), at: "A1", in: 0)
    }
}

@Test func spreadsheetDelimitedEditsKeepIdentifiersAndFormulaLikeTextAcrossExcel() throws {
    for delimiter: Character in [",", "\t"] {
        let fields = ["0007", "1234567890123456789012345", "1-2", "=2+3", "draft"]
        let csv = Data((fields.joined(separator: String(delimiter)) + "\r\n").utf8)
        let book = try Spreadsheet.importingDelimited(csv, delimiter: delimiter)
        let edited = try book.setting(SheetCell("E1", .text("approved")), in: 0)
        let xlsx = try Spreadsheet.importingExcel(edited.xlsx())
        #expect(xlsx == edited)
        let literal = try xlsx.delimited(sheet: 0, delimiter: delimiter, protectText: false)
        #expect(try Spreadsheet.importingDelimited(literal, delimiter: delimiter) == edited)
        let safe = try xlsx.delimited(sheet: 0, delimiter: delimiter)
        let reopened = try Spreadsheet.importingDelimited(safe, delimiter: delimiter)
        #expect(reopened.sheets[0].cells.map(\.content) == [fields[0], fields[1], "1-2", "'=2+3", "approved"].map(SheetCell.Content.text))
    }
}
