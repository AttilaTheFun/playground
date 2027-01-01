import Foundation
@_spi(Office) import ShakerMedia
import Testing

// Excel permits omitted row and cell addresses in consecutive records.
private func worksheet(repeating row: String, rows: Int) -> Data {
    let xml = """
    <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
      <sheetData>\(String(repeating: row, count: rows))</sheetData>
    </worksheet>
    """
    return Data(xml.utf8)
}

private func workbook(repeating row: String, rows: Int) throws -> Data {
    var parts = try OfficeArchive.read(Spreadsheet().xlsx())
    parts["xl/worksheets/sheet1.xml"] = worksheet(repeating: row, rows: rows)
    return try OfficeArchive.write(parts)
}

@Test func excelAcceptsTwentyThousandFormattedCellsBeyondOrdinaryXMLBudget() throws {
    // 210,000 elements and attributes before the worksheet wrapper.
    let cell = #"<c t="inlineStr" s="0"><is><t xml:space="preserve"> Line </t></is></c>"#
    let row = """
    <row spans="1:2" ht="16" customHeight="1" outlineLevel="0" hidden="0" collapsed="0" thickTop="0" thickBot="0">\(cell)\(cell)</row>
    """
    let data = try workbook(repeating: row, rows: 10_000)
    let book = try Spreadsheet.importingExcel(data)
    let sheet = try #require(book.sheets.first)
    #expect(sheet.cells.count == 20_000)
    #expect(sheet.cell(at: "B10000")?.content == .text(" Line "))
}

@Test func excelReportsActualCellCountBeforeConversion() throws {
    let cell = #"<c t="n" s="0"><v>42</v></c>"#
    let data = try workbook(repeating: "<row>\(String(repeating: cell, count: 10))</row>", rows: 5_000)
    do {
        _ = try Spreadsheet.importingExcel(data)
        Issue.record("Accepted a 50,000-cell sheet")
    } catch {
        #expect(error.localizedDescription.contains("50,000 cells"))
        #expect(error.localizedDescription.contains("20,000 across all sheets"))
    }
}

@Test func excelCountsBlankRecordsOnEarlierSheets() throws {
    let empty = Spreadsheet(sheets: [Worksheet(name: "First"), Worksheet(name: "Second")])
    var parts = try OfficeArchive.read(empty.xlsx())
    let row = "<row>\(String(repeating: "<c/>", count: 10))</row>"
    parts["xl/worksheets/sheet1.xml"] = worksheet(repeating: row, rows: 1)
    parts["xl/worksheets/sheet2.xml"] = worksheet(repeating: row, rows: 2_000)
    do {
        _ = try Spreadsheet.importingExcel(OfficeArchive.write(parts))
        Issue.record("Accepted more than 20,000 records across sheets")
    } catch {
        #expect(error.localizedDescription.contains("20,000 cells plus 10 on earlier sheets"))
    }
}
