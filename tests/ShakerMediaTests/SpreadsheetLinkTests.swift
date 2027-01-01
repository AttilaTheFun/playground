import Foundation
@_spi(Office) import ShakerMedia
import Testing

private let linkedBook = Spreadsheet(sheets: [
    Worksheet(name: "Index", cells: [
        SheetCell("A1", .text("Rates"), link: "#cell:'Sam''s List'!$B$2"),
        SheetCell("B1", .number(2), style: .init(italic: true), link: "#cell:A1"),
        SheetCell("C1", .text("Mail"), link: "mailto:a@example.org?subject=Next%20steps"),
        SheetCell("D1", .text("Web"), link: "https://example.org/?a=1&b=2"),
        SheetCell("E1", .blank, link: "#cell:C1"),
    ]),
    Worksheet(name: "Sam's List", cells: [SheetCell("B2", .text("Hello"), link: "#cell:Index!B1")])
])

@Test func spreadsheetPreservesCellJumpsAndEmailThroughEditsAndExcel() throws {
    let bytes = try linkedBook.xlsx()
    let parts = try OfficeArchive.read(bytes)
    let rels = String(decoding: try #require(parts["xl/worksheets/_rels/sheet1.xml.rels"]), as: UTF8.self)
    #expect(!rels.contains("Sam"))
    #expect(rels.contains("mailto:a@example.org?subject=Next%20steps"))
    let book = try Spreadsheet.importingExcel(bytes)
    #expect(book == linkedBook)
    #expect(try Spreadsheet(swiftSource: book.swiftSource()) == book)
    let renamed = try book.renaming(sheet: 1, to: "New 'prices")
    #expect(renamed.sheets[0].cells[0].link == "#cell:'New ''prices'!$B$2")
    let inserted = try renamed.insertingRow(1, in: 1)
    #expect(inserted.sheets[0].cells[0].link == "#cell:'New ''prices'!$B$3")
    #expect(inserted.sheets[1].cell(at: "B3")?.link == "#cell:Index!B1")
    let deleted = try inserted.deletingColumn(2, in: 1)
    #expect(deleted.sheets[0].cells[0].link == nil)
    #expect(deleted.warnings.contains { $0.contains("deleted cells") })
    #expect(try Spreadsheet.importingExcel(deleted.xlsx()) == deleted)
}

@Test func spreadsheetRejectsUnsafeMixedAndNonCellTargets() throws {
    let original = try OfficeArchive.read(linkedBook.xlsx())
    var bad = original
    let path = "xl/worksheets/_rels/sheet1.xml.rels"
    let rels = String(decoding: try #require(original[path]), as: UTF8.self)
    bad[path] = Data(rels.replacingOccurrences(of: "mailto:a@example.org?subject=Next%20steps", with: "#cell:A1")
        .replacingOccurrences(of: "https://example.org/", with: "file:///invalid").utf8)
    let page = "xl/worksheets/sheet1.xml"
    let xml = String(decoding: try #require(original[page]), as: UTF8.self)
    bad[page] = Data(xml.replacingOccurrences(of: #"location="A1""#, with: #"location="[Other.xlsx]Sheet1!A1""#)
        .replacingOccurrences(of: "</hyperlinks>", with: #"<hyperlink ref="A2:C3" location="B2"/></hyperlinks>"#).utf8)
    let imported = try Spreadsheet.importingExcel(OfficeArchive.write(bad))
    #expect(imported.warnings.contains { $0.contains("worksheet link") })
    #expect(imported.warnings.contains { $0.contains("Internal links") })
    #expect(imported.warnings.contains { $0.contains("ranges") })
    #expect(imported.sheets[0].cells[1...3].allSatisfy { $0.link == nil })
    #expect(imported.sheets[0].cell(at: "D1")?.input == "Web")
    for value in ["#cell:SUM(A1)", "#cell:Missing!A1", "#cell:[Other]Sheet1!A1", "#cell:A1:A2", "#slide:2", "javascript:run()"] {
        #expect(throws: SpreadsheetFailure.link) { try linkedBook.setting(SheetCell("A2", .blank, link: value), in: 0) }
    }
}

@Test func spreadsheetRejoinsSplitWebFragmentsWithoutMixingCellAndEmailTargets() throws {
    var parts = try OfficeArchive.read(linkedBook.xlsx())
    let key = "xl/worksheets/sheet1.xml"
    let xml = String(decoding: try #require(parts[key]), as: UTF8.self)
    parts[key] = Data(xml.replacingOccurrences(of: #"r:id="linkD1""#, with: #"r:id="linkD1" location="plan""#)
        .replacingOccurrences(of: #"r:id="linkC1""#, with: #"r:id="linkC1" location="Sheet!B1""#).utf8)
    let result = try Spreadsheet.importingExcel(OfficeArchive.write(parts))
    #expect(result.sheets[0].cell(at: "D1")?.link == "https://example.org/?a=1&b=2#plan")
    #expect(result.sheets[0].cell(at: "C1")?.link == nil)
    #expect(result.warnings.contains { $0.contains("Ambiguous cell links") })
    #expect(try Spreadsheet.importingExcel(result.xlsx()) == result)
}
