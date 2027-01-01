import Foundation
@_spi(Office) import ShakerMedia
import Testing

@Test func spreadsheetBudgetLeavesCompletedAndSavedCellsReadable() throws {
    var cells: [SheetCell] = [
        SheetCell("A1", .formula("=Z2", cached: .number(-1))),
        SheetCell("Z1", .number(20)),
    ]
    for row in 2...8 {
        cells.append(SheetCell("A\(row)", .formula("=SUM(B\(row):K10000)")))
    }
    cells.append(SheetCell("A9", .formula("=A8+1", cached: .number(77))))
    cells.append(SheetCell("A10", .formula("=1+2")))
    // A later dependency was completed before the limit was reached.
    cells.append(SheetCell("Z2", .formula("=Z1+1", cached: .number(-2))))
    let book = Spreadsheet(sheets: [Worksheet(name: "Work", cells: cells)])
    let grid = try book.calculated()
    #expect(grid.value(sheet: 0, address: "Z1") == .number(20))
    #expect(grid.value(sheet: 0, address: "Z2") == .number(21))
    #expect(grid.warning(sheet: 0, address: "Z2") == nil)
    #expect(grid.value(sheet: 0, address: "A1") == .number(21))
    #expect(grid.warning(sheet: 0, address: "A1") == nil)
    #expect(grid.value(sheet: 0, address: "A8") == .error("#LIMIT!"))
    #expect(grid.value(sheet: 0, address: "A9") == .number(77))
    #expect(grid.warning(sheet: 0, address: "A9")?.contains("saved") == true)
    #expect(grid.value(sheet: 0, address: "A10") == .error("#LIMIT!"))
    #expect(grid.warning(sheet: 0, address: "A10")?.contains("limit") == true)
    #expect(grid.warnings.contains { $0.contains("limit") })
    #expect(grid.cell(sheet: 0, address: "A10")?.input == "=1+2")
    let parts = try OfficeArchive.read(book.xlsx())
    let xml = String(decoding: try #require(parts["xl/worksheets/sheet1.xml"]), as: UTF8.self)
    #expect(xml.contains("<f>A8+1</f><v>77</v>"))
    #expect(xml.contains("<f>1+2</f></c>"))
}

@Test func spreadsheetRunningTotalsRespectOrderSheetsAndFailures() throws {
    let ledger = Worksheet(name: "Ledger", cells: [
        SheetCell("B1", .number(1e20)), SheetCell("B2", .number(-1e20)),
        SheetCell("C1", .formula("=SUM(B1:B2)")),
        SheetCell("C2", .formula("=SUM(B3:B1)")),
        SheetCell("C3", .formula("=SUM(Other!B1:B3)")),
        SheetCell("C4", .formula("=SUM(1,B1:B3)")),
        SheetCell("C5", .formula("=SUM(B2:B3)")),
        SheetCell("C6", .formula("=SUM(B1:B4)")),
        SheetCell("C7", .formula("=SUM(B1:B5)")),
        SheetCell("B3", .formula("=1+2")), SheetCell("B4", .formula("=1/0")),
    ])
    let other = Worksheet(name: "Other", cells: [SheetCell("B1", .number(9))])
    let result = try Spreadsheet(sheets: [ledger, other]).calculated()
    let expected: [SheetValue] = [
        .number(0), .number(3), .number(9), .number(3), .number(-1e20), .error("#DIV/0!"), .error("#DIV/0!")
    ]
    for (i, value) in expected.enumerated() {
        #expect(result.value(sheet: 0, address: "C\(i + 1)") == value)
    }
}

@Test func spreadsheetFilledRunningTotalsAvoidRepeatedWork() throws {
    var cells = [SheetCell]()
    for row in 1...1200 {
        cells.append(SheetCell("B\(row)", .number(Double(row))))
        cells.append(SheetCell("C\(row)", .formula("=SUM(B$1:B\(row))")))
    }
    let book = Spreadsheet(sheets: [Worksheet(name: "Ledger", cells: cells)])
    let grid = try book.calculated()
    #expect(grid.warnings.isEmpty)
    #expect(grid.value(sheet: 0, address: "C1000") == .number(500_500))
    #expect(grid.value(sheet: 0, address: "C1200") == .number(720_600))
    let changed = try book.setting(SheetCell("B2", .text("void")), in: 0).calculated()
    #expect(changed.value(sheet: 0, address: "C1200") == .number(720_598))
}

@Test func spreadsheetRoundsGeneralAndComparisonsWithoutChangingStoredNumbers() throws {
    let raw = 1.2345678901234567
    let book = Spreadsheet(sheets: [Worksheet(name: "Amounts", cells: [
        SheetCell("A1", .number(raw)), SheetCell("A2", .formula("=0.1+0.2")),
        SheetCell("A3", .formula("=0.1+0.2=0.3")), SheetCell("A4", .formula("=A2>0.3")),
        SheetCell("A5", .formula("=\"Cost \"&A2")),
        SheetCell("A6", .formula("=1.00000000000001>1")),
        SheetCell("A7", .formula("=1E-20=0")),
    ])])
    let grid = try book.calculated()
    #expect(grid.value(sheet: 0, address: "A2") == .number(0.1 + 0.2))
    #expect(SheetStyle().formatted(grid.value(sheet: 0, address: "A2")) == "0.3")
    #expect(SheetStyle().formatted(.number(raw)) == "1.23456789012346")
    #expect(SheetStyle().formatted(.number(-raw)) == "-1.23456789012346")
    #expect(SheetStyle().formatted(.number(-0.0)) == "0")
    #expect(SheetStyle().formatted(.number(999_999_999_999_999)) == "999999999999999")
    #expect(grid.value(sheet: 0, address: "A3") == .boolean(true))
    #expect(grid.value(sheet: 0, address: "A4") == .boolean(false))
    #expect(grid.value(sheet: 0, address: "A5") == .text("Cost 0.3"))
    #expect(grid.value(sheet: 0, address: "A6") == .boolean(true))
    #expect(grid.value(sheet: 0, address: "A7") == .boolean(false))
    #expect(grid.cell(sheet: 0, address: "A1")?.input == String(raw))
    #expect(try Spreadsheet(swiftSource: book.swiftSource()) == book)
    let parts = try OfficeArchive.read(book.xlsx())
    let xml = String(decoding: try #require(parts["xl/worksheets/sheet1.xml"]), as: UTF8.self)
    #expect(xml.contains("<v>\(raw)</v>"))
    #expect(xml.contains("<v>\(0.1 + 0.2)</v>"))
}

@Test func spreadsheetUnsupportedFunctionsListAlternatives() throws {
    let book = Spreadsheet(sheets: [Worksheet(name: "Report", cells: [
        SheetCell("A1", .formula("=FUTURE(1)")),
        SheetCell("A2", .formula("=FUTURE(2)", cached: .number(2))),
    ])])
    let result = try book.calculated()
    for address in ["A1", "A2"] {
        let notice = try #require(result.warning(sheet: 0, address: address))
        #expect(["SUM", "COUNT", "MIN", "MAX", "AVERAGE", "IF"].allSatisfy { notice.contains($0) })
    }
}
