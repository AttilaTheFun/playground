import Foundation
import ShakerMedia
import Testing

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
