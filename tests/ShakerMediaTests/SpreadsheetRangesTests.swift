import ShakerMedia
import Testing

@Test func spreadsheetRangeViewsRetainOriginalEditableAddresses() throws {
    let book = Spreadsheet.starter
    let snapshot = try book.calculated()
    let sorted = try snapshot.rowIndices(sheet: 0, rows: 2...4, sortColumn: 2)
    #expect(sorted == [3, 4, 2])
    #expect(try snapshot.rowIndices(sheet: 0, rows: 2...4, sortColumn: 3, descending: true) == [3, 4, 2])
    #expect(try snapshot.rowIndices(sheet: 0, rows: 2...4, filterColumn: 1, containing: "PEr") == [2])
    #expect(try snapshot.rowIndices(sheet: 0, rows: 2...4, filterColumn: 3, containing: "$2") == [3, 4])
    #expect(try snapshot.tsv(sheet: 0, rows: sorted, columns: 1...3) == "Ink\t3\t24\r\nTubes\t8\t20\r\nPaper\t40\t14\r\n")
    let edited = try book.setting(SheetCell("B\(sorted[0])", .number(1)), in: 0)
    #expect(try edited.calculated().value(sheet: 0, address: "C5") == .number(42))
    #expect(snapshot.value(sheet: 0, address: "C5") == .number(58))
}

@Test func spreadsheetRangeOrderingIsStableAndBlankLast() throws {
    let sheet = Worksheet(name: "Data", cells: [
        SheetCell("A1", .text("FoO")), SheetCell("A2", .text("foo")), SheetCell("A3", .number(10)),
        SheetCell("A4", .boolean(true)), SheetCell("A6", .number(2)), SheetCell("A7", .error("#N/A")),
        SheetCell("B1", .number(0.5), style: SheetStyle(format: .dateTime)),
    ])
    let grid = try Spreadsheet(sheets: [sheet], date1904: true).calculated()
    #expect(try grid.rowIndices(sheet: 0, rows: 1...7, sortColumn: 1) == [6, 3, 1, 2, 4, 7, 5])
    #expect(try grid.rowIndices(sheet: 0, rows: 1...7, sortColumn: 1, descending: true) == [7, 4, 1, 2, 3, 6, 5])
    #expect(try grid.rowIndices(sheet: 0, rows: 1...7, filterColumn: 2, containing: "1904") == [1])
    #expect(try grid.rowIndices(sheet: 0, rows: 1...7, filterColumn: 1, containing: "unknown").isEmpty)
    #expect(throws: SpreadsheetFailure.address) { try grid.rowIndices(sheet: 0, rows: Int.min...Int.max) }
    #expect(throws: SpreadsheetFailure.address) { try grid.rowIndices(sheet: 0, rows: 1...7, sortColumn: 257) }
}

@Test func spreadsheetRangeCopyKeepsTextExplicitAndPasteBounded() throws {
    let book = try Spreadsheet().pasting("=1+2\t\"a\tb\"\n5\t3", at: "A1", in: 0)
    let calc = try book.calculated()
    #expect(try calc.tsv(sheet: 0, rows: [1], columns: 1...2) == "'=1+2\t\"a\tb\"\r\n")
    let literal = try calc.tsv(sheet: 0, rows: [1, 2], columns: 1...2, protectText: false)
    #expect(try Spreadsheet().pasting(literal, at: "A1", in: 0) == book)
    #expect(throws: SpreadsheetFailure.cellCount) { try calc.tsv(sheet: 0, rows: Array(1...100), columns: 1...256) }
    #expect(throws: SpreadsheetFailure.address) { try calc.tsv(sheet: 0, rows: [0], columns: 1...3) }
    #expect(throws: SpreadsheetFailure.address) { try calc.tsv(sheet: 0, rows: [1], columns: Int.min...Int.max) }
}
