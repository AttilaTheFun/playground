import Foundation
@_spi(Office) import ShakerMedia
import Testing

private func exportSheet(_ file: Data) throws -> String {
    let parts = try OfficeArchive.read(file)
    return String(decoding: try #require(parts["xl/worksheets/sheet1.xml"]), as: UTF8.self)
}

@Test func excelReplacesUnexportableFormulasWithoutChangingTheSource() throws {
    let cells = [
        SheetCell("A1", .formula("='[Other.xlsx]Data'!$C$2", cached: .number(1.2345678901234567))),
        SheetCell("B1", .formula("=SUM(Sales[Price])", cached: .boolean(false))),
        SheetCell("C1", .formula("=Subtotal2025", cached: .text("=1+2"))),
        SheetCell("D1", .formula("=1+")),
        SheetCell("E1", .formula("=Missing!B1", cached: .error("#N/A"))),
        SheetCell("F1", .formula("=[1]Budget!A2")),
        SheetCell("G1", .text("=2+2")),
    ]
    let book = Spreadsheet(sheets: [Worksheet(name: "Budget", cells: cells)])
    let file = try book.xlsx()
    let xml = try exportSheet(file)
    #expect(!xml.contains("<f>"))
    #expect(xml.contains("<v>1.2345678901234567</v>"))
    let sheet = try Spreadsheet.importingExcel(file).sheets[0]
    #expect(sheet.cells.map(\.content) == [
        .number(1.2345678901234567), .boolean(false), .text("=1+2"), .text("=1+"),
        .error("#N/A"), .text("=[1]Budget!A2"), .text("=2+2"),
    ])
    #expect(book.sheets[0].cells == cells)
}

@Test func excelChecksEveryBranchAndTheWholeExpression() throws {
    let expressions = [
        #"=IF(TRUE,1,WEBSERVICE("https://example.invalid"))"#,
        #"=INDIRECT("[1]Budget!A1")"#, "=SUM(A1:A1048576)+TaxRate",
        "=ROUND(5)", "=1+", "=IF(TRUE,42,Missing!A1)", "=SUM(Data:Missing!A2)",
        "=SUM('[1]Data:Data'!A2)", "=ſum(A1)", "=A1048577", "=XFE1",
    ]
    let cells = expressions.enumerated().map { SheetCell("B\($0.offset + 1)", .formula($0.element, cached: .number(5))) }
    let book = Spreadsheet(sheets: [Worksheet(name: "Data", cells: cells)])
    let file = try book.xlsx()
    #expect(try !exportSheet(file).contains("<f>"))
    let values = try Spreadsheet.importingExcel(file).sheets[0].cells
    #expect(values.map(\.content) == Array(repeating: .number(5), count: expressions.count))
}

@Test func excelKeepsSelfContainedFormulasAndCachesWithoutForcingRecalculation() throws {
    let book = Spreadsheet(sheets: [
        Worksheet(name: "Summary", cells: [
            SheetCell("A1", .formula("=ROUND('My data'!$A$1,2)", cached: .number(1.23))),
            SheetCell("A2", .formula("=SUM(A4:A1048576)", cached: .number(0))),
            SheetCell("A3", .formula(#"="[1]Budget!A2""#)),
        ]),
        Worksheet(name: "My data", cells: [SheetCell("A1", .number(1.234))]),
    ])
    let file = try book.xlsx()
    let parts = try OfficeArchive.read(file)
    let workbook = String(decoding: try #require(parts["xl/workbook.xml"]), as: UTF8.self)
    #expect(!workbook.contains(#"fullCalcOnLoad="1""#))
    let xml = try exportSheet(file)
    #expect(xml.contains("</f><v>1.23</v>"))
    #expect(xml.contains("<f>SUM(A4:A1048576)</f><v>0</v>"))
    #expect(try Spreadsheet.importingExcel(file) == book)
}

@Test func excelWarnsAboutUnknownCallsAndNamesBeforeExport() throws {
    let book = Spreadsheet(sheets: [
        Worksheet(name: "Plan", cells: [SheetCell("C2", .formula("=FUTURE(7)", cached: .number(0)))]),
        Worksheet(name: "Other", cells: [SheetCell("C2", .formula("=AnnualCost"))]),
    ])
    let warning = try #require(book.excelExportWarning)
    for phrase in ["2 formulas", "saved value", "literal text", "Plan!C2", "Other!C2"] {
        #expect(warning.contains(phrase))
    }
    let copy = try Spreadsheet.importingExcel(book.xlsx())
    #expect(copy.sheets[0].cell(at: "C2")?.content == .number(0))
    #expect(copy.sheets[1].cell(at: "C2")?.content == .text("=AnnualCost"))
    #expect(copy.excelExportWarning == nil)
    #expect(Spreadsheet.starter.excelExportWarning == nil)
}

@Test func excelSeparatesEmptyTextResultsFromMissingValues() throws {
    let book = Spreadsheet(sheets: [Worksheet(name: "Plan", cells: [
        SheetCell("A1", .formula("=UnknownValue", cached: .text(""))),
        SheetCell("B1", .formula("=UnknownValue", cached: .blank)),
        SheetCell("C1", .formula("=1+", cached: .text("=_x003D_&<>"))),
        SheetCell("D1", .formula("=UnknownValue", cached: .boolean(true))),
    ])])
    let warning = try #require(book.excelExportWarning)
    #expect(warning.contains("4 formulas"))
    #expect(warning.contains("…"))
    let file = try book.xlsx()
    let copy = try Spreadsheet.importingExcel(file)
    #expect(copy.sheets[0].cells.map(\.content) == [
        .text(""), .text("=UnknownValue"), .text("=_x003D_&<>"), .boolean(true),
    ])
}
