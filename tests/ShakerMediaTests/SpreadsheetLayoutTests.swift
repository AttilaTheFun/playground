import ShakerMedia
import Testing

@Test func spreadsheetMergesNeverHideAuthoredValues() throws {
    let original = Spreadsheet.starter
    #expect(throws: SpreadsheetFailure.merge) { try original.merging("A1:C1", in: 0) }
    let merged = try original.merging("a5:B5", in: 0)
    #expect(merged.sheets[0].mergedRange(at: "B5") == "A5:B5")
    #expect(throws: SpreadsheetFailure.merge) { try merged.merging("B5:B6", in: 0) }
    #expect(throws: SpreadsheetFailure.merge) { try merged.setting(SheetCell("B5", .number(0)), in: 0) }
    #expect(try merged.unmerging("B5", in: 0) == original)
    let frozen = Spreadsheet(sheets: [Worksheet(name: "Header", frozenRows: 1, frozenColumns: -1)])
    #expect(throws: SpreadsheetFailure.style) { try frozen.validate() }
}

@Test func spreadsheetMergedHeadersKeepOneEditableValueAcrossPages() throws {
    let page = Worksheet(name: "Schedule", cells: [
        SheetCell("A1", .text("Year")), SheetCell("A2", .text("Team")), SheetCell("B2", .number(1)),
    ], mergedCells: ["A1:IV1", "A2:A1000"])
    let book = try Spreadsheet.importingExcel(Spreadsheet(sheets: [page]).xlsx())
    let sheet = book.sheets[0]
    let across = sheet.contentAddress(at: SheetAddress(row: 1, column: 256))
    let down = sheet.contentAddress(at: SheetAddress(row: 900, column: 1))
    #expect(across.name == "A1")
    #expect(down.name == "A2")
    #expect(sheet.contentAddress(at: SheetAddress(row: 2, column: 2)).name == "B2")
    let edited = try book.setting(SheetCell(down.name, .text("Crew")), in: 0)
    #expect(edited.sheets[0].cell(at: "A2")?.content == .text("Crew"))
    #expect(edited.sheets[0].cell(at: "A900") == nil)
    #expect(edited.sheets[0].mergedCells == page.mergedCells)
}

@Test func spreadsheetFormattingRespectsEpochAndHandlesRollover() {
    let date = SheetStyle(format: .date)
    let time = SheetStyle(format: .time)
    let stamp = SheetStyle(format: .dateTime)
    #expect(date.formatted(.number(0), date1904: true) == "1904-01-01")
    #expect(date.formatted(.number(59), date1904: true) == "1904-02-29")
    #expect(date.formatted(.number(2_957_003), date1904: true) == "9999-12-31")
    #expect(stamp.formatted(.number(59.999999)) == "1900-02-29 00:00:00")
    #expect(stamp.formatted(.number(1462.25)) == "1904-01-01 06:00:00")
    #expect(time.formatted(.number(0.5)) == "12:00:00")
    #expect(time.formatted(.number(Double.greatestFiniteMagnitude)) == SheetValue.number(.greatestFiniteMagnitude).display)
}

@Test func spreadsheetStructuralEditsFollowAbsoluteAndCrossSheetReferences() throws {
    let input = Worksheet(name: "Raw Data", cells: [
        SheetCell("A1", .number(5)), SheetCell("A2", .number(7)),
        SheetCell("B4", .formula("=SUM($A$1:$A2)")),
        SheetCell("C4", .formula("=A2")),
    ], columnWidths: [1: 50], rowHeights: [2: 25], mergedCells: ["B4:B5"], frozenRows: 2, frozenColumns: 1)
    let view = Worksheet(name: "View", cells: [
        SheetCell("B1", .formula("=SUM('Raw Data'!A2:$A$1)")),
        SheetCell("B2", .formula("=UNKNOWN(\"A1\", 'Raw Data'!A1, A1)", cached: .number(7))),
    ])
    let book = Spreadsheet(sheets: [input, view])
    let inserted = try book.insertingRow(2, in: 0).insertingColumn(1, in: 0)
    #expect(inserted.sheets[0].cell(at: "C5")?.input == "=SUM($B$1:$B3)")
    #expect(inserted.sheets[1].cell(at: "B1")?.input == "=SUM('Raw Data'!B3:$B$1)")
    #expect(inserted.sheets[1].cell(at: "B2")?.input == "=UNKNOWN(\"A1\", 'Raw Data'!B1, A1)")
    #expect(inserted.sheets[0].mergedCells == ["C5:C6"])
    #expect(inserted.sheets[0].columnWidths == [2: 50])
    #expect(inserted.sheets[0].rowHeights == [3: 25])
    #expect(inserted.sheets[0].frozenRows == 3 && inserted.sheets[0].frozenColumns == 2)
    #expect(try inserted.calculated().value(sheet: 1, address: "B1") == .number(12))
    #expect(try inserted.deletingColumn(1, in: 0).deletingRow(2, in: 0) == book)
    let deleted = try book.deletingRow(2, in: 0)
    #expect(deleted.sheets[0].cell(at: "C3")?.input == "=#REF!")
    #expect(try deleted.calculated().value(sheet: 0, address: "C3") == .error("#REF!"))
    #expect(try deleted.calculated().value(sheet: 1, address: "B1") == .number(5))
    #expect(try deleted.insertingRow(1, in: 0).sheets[0].cell(at: "C4")?.input == "=#REF!")
}

@Test func spreadsheetRejectsUnsafeReferenceChanges() throws {
    let edge = try Spreadsheet().setting(SheetCell("IV10000", .number(1)), in: 0)
    #expect(throws: SpreadsheetFailure.address) { try edge.insertingRow(1, in: 0) }
    #expect(throws: SpreadsheetFailure.address) { try edge.insertingColumn(256, in: 0) }
    let external = try Spreadsheet().setting(SheetCell("B1", .formula("=[Other]Sheet1!B1")), in: 0)
    #expect(throws: SpreadsheetFailure.formulaEdit("Sheet1!B1")) { try external.deletingColumn(1, in: 0) }
}

@Test func spreadsheetDisplayRoundsHalfCentsBeforeBinaryScalingChangesTheTie() {
    let money = SheetStyle(format: .currency)
    #expect(money.formatted(.number(10.075)) == "$10.08")
    #expect(money.formatted(.number(10.075.nextDown)) == "$10.07")
    #expect(money.formatted(.number(-10.075)) == "-$10.08")
    #expect(money.formatted(.number(-0.004)) == "$0.00")
    #expect(SheetStyle(format: .decimal).formatted(.number(1.005)) == "1.01")
    #expect(SheetStyle(format: .decimal).formatted(.number(9.995)) == "10.00")
    #expect(SheetStyle(format: .percent).formatted(.number(0.00015)) == "0.02%")
}
