import ShakerMedia
import Testing

@Test func spreadsheetAddressesUseOneBasedCoordinates() {
    for (name, column) in [("A", 1), ("Z", 26), ("AA", 27), ("IV", 256)] {
        let address = SheetAddress(row: 10_000, column: column)
        #expect(address.name == name + "10000")
        #expect(SheetAddress(name.lowercased() + "10000") == address)
    }
    for name in ["", "0", "X", "1A", "a00", "A01", "B1D", "$A1", "AA-2", "IW1", "IV10001", "A9999999"] {
        #expect(SheetAddress(name) == nil)
    }
    #expect(SheetAddress(row: 1, column: .max).name == "")
}

@Test func spreadsheetEntryRetainsQuotedTextAndRawTypes() {
    #expect(SheetCell.Content.parse("=1+1") == .formula("=1+1"))
    #expect(SheetCell.Content.parse("'=1+1") == .text("=1+1"))
    #expect(SheetCell.Content.parse("''Hello") == .text("'Hello"))
    #expect(SheetCell.Content.parse("-.35e2") == .number(-35))
    #expect(SheetCell.Content.parse("false") == .boolean(false))
    #expect(SheetCell.Content.parse("1e10000") == .text("1e10000"))
    for text in ["", "  spaced  ", "FALSE", "123", "'quote", "=C2+1", "é🌍", "123\n456"] {
        let cell = SheetCell("b1", .text(text))
        #expect(cell.address == "B1")
        #expect(SheetCell.Content.parse(cell.input) == .text(text))
    }
}

@Test func spreadsheetFormattingPreservesValuesAndExcelLeapDay() {
    let date = SheetStyle(format: .date)
    for (number, string) in [(1, "1900-01-01"), (59, "1900-02-28"), (60, "1900-02-29"),
                             (61, "1900-03-01"), (25569, "1970-01-01"), (2958465, "9999-12-31")] {
        #expect(date.formatted(.number(Double(number))) == string)
    }
    #expect(SheetStyle(format: .percent).formatted(.number(0.2)) == "20.00%")
    #expect(SheetStyle(format: .currency).formatted(.number(-3.5)) == "-$3.50")
    #expect(SheetStyle(format: .integer).formatted(.number(7.5)) == "8")
    #expect(SheetStyle(format: .decimal).formatted(.text("001")) == "001")
    #expect(SheetStyle(format: .decimal).formatted(.number(.greatestFiniteMagnitude)) != "")
}

@Test func spreadsheetSparseEditsAndRenameKeepCachesAndQuotedStrings() throws {
    let original = Spreadsheet(sheets: [
        Worksheet(name: "Data", cells: [SheetCell("A1", .number(7))]),
        Worksheet(name: "Report", cells: [
            SheetCell("A1", .formula("=CUSTOM(data!$A$1,'Data'!A1,\"Data!A1\",[Other]Data!A1)", cached: .number(9))),
        ]),
    ], warnings: ["Imported"])
    let renamed = try original.renaming(sheet: 0, to: "John's 🧮")
    #expect(renamed.sheets[1].cell(at: "A1")?.content ==
        .formula("=CUSTOM('John''s 🧮'!$A$1,'John''s 🧮'!A1,\"Data!A1\",[Other]Data!A1)", cached: .number(9)))
    #expect(renamed.warnings == ["Imported"])
    let styled = try renamed.setting(SheetCell("A1", .blank, style: SheetStyle(bold: true)), in: 0)
    #expect(styled.sheets[0].cells.count == 1)
    #expect(try styled.setting(SheetCell("A1", .blank), in: 0).sheets[0].cells.isEmpty)
    #expect(original.sheets[0].cells[0].content == .number(7))
    #expect(throws: SpreadsheetFailure.sheetName) { try original.addingSheet(named: "REPORT") }
    #expect(throws: SpreadsheetFailure.sheetName) { try original.renaming(sheet: 0, to: "a/b") }
}

@Test func spreadsheetValidationRejectsAmbiguousAndOversizedData() throws {
    try Spreadsheet.starter.validate()
    let book = Spreadsheet()
    #expect(throws: SpreadsheetFailure.sheetCount) { try Spreadsheet(sheets: []).validate() }
    #expect(throws: SpreadsheetFailure.address) { try book.setting(SheetCell("A0", .blank), in: 0) }
    #expect(throws: SpreadsheetFailure.number) { try book.setting(SheetCell("A1", .number(.nan)), in: 0) }
    #expect(throws: SpreadsheetFailure.style) {
        try book.setting(SheetCell("A1", .blank, style: SheetStyle(fontSize: .infinity)), in: 0)
    }
    #expect(throws: SpreadsheetFailure.formula) {
        try book.setting(SheetCell("A1", .formula("=" + String(repeating: "1", count: 4096))), in: 0)
    }
    let cell = SheetCell("A1", .number(1))
    #expect(throws: SpreadsheetFailure.duplicate) {
        try Spreadsheet(sheets: [Worksheet(name: "Test", cells: [cell, cell])]).validate()
    }
    #expect(throws: SpreadsheetFailure.cellCount) {
        let cells = Array(repeating: cell, count: Spreadsheet.cellLimit + 1)
        try Spreadsheet(sheets: [Worksheet(name: "Test", cells: cells)]).validate()
    }
}

@Test func spreadsheetRenamesRejectSheetRangeEndpointsWithoutLosingCaches() throws {
    for expression in ["=SUM(Jan:Mar!A2)", "=SUM('Jan:Mar'!A2)", "=SUM('JAN' : 'Mar'!A2)"] {
        let summary = SheetCell("A1", .formula(expression, cached: .number(73)))
        let original = Spreadsheet(sheets: [
            Worksheet(name: "Jan", cells: [SheetCell("A2", .number(73))]),
            Worksheet(name: "Feb", cells: [summary]),
            Worksheet(name: "Mar")
        ])
        let book = try Spreadsheet.importingExcel(original.xlsx())
        for endpoint in [0, 2] {
            #expect(throws: SpreadsheetFailure.referenceEdit) { try book.renaming(sheet: endpoint, to: "New") }
        }
        let edited = try book.renaming(sheet: 1, to: "Middle")
        #expect(edited.sheets[1].cell(at: "A1") == summary)
        let values = try edited.calculated()
        #expect(values.value(sheet: 1, address: "A1") == .number(73))
        #expect(values.warning(sheet: 1, address: "A1")?.contains("saved value") == true)
        #expect(try Spreadsheet.importingExcel(edited.xlsx()) == edited)
    }
}

@Test func spreadsheetRenamesKeepExternalRangesAndQuotedTextIntact() throws {
    let expression = "=CUSTOM(Jan!A1:Jan!B2,\"Jan:Mar!A1\",[1]Feb:Jan!A1,'[2]Feb:Jan'!A2)"
    let book = Spreadsheet(sheets: [Worksheet(name: "Jan", cells: [SheetCell("C3", .formula(expression))])])
    let renamed = try book.renaming(sheet: 0, to: "First")
    #expect(renamed.sheets[0].cell(at: "C3")?.input ==
        "=CUSTOM('First'!A1:'First'!B2,\"Jan:Mar!A1\",[1]Feb:Jan!A1,'[2]Feb:Jan'!A2)")
}

@Test func spreadsheetQuarterNamesDoNotBecomeCellReferences() throws {
    // Q1 and Q3 are also valid A1 addresses. Reinterpreting this as the
    // local Q1:A2 rectangle would silently replace a saved total with zero.
    let total = SheetCell("Z1", .formula("=SUM(Q1:Q3!A2)", cached: .number(73)))
    let book = Spreadsheet(sheets: [
        Worksheet(name: "Q1", cells: [SheetCell("A2", .number(73))]),
        Worksheet(name: "Q3", cells: [total])
    ])
    let grid = try book.calculated()
    #expect(grid.value(sheet: 1, address: "Z1") == .number(73))
    #expect(grid.warning(sheet: 1, address: "Z1")?.contains("saved value") == true)
    #expect(throws: SpreadsheetFailure.referenceEdit) { try book.renaming(sheet: 0, to: "First") }
    #expect(throws: SpreadsheetFailure.formulaEdit("Q3!Z1")) { try book.insertingRow(1, in: 1) }
}
