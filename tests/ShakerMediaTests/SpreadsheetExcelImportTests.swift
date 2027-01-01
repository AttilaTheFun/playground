import Foundation
@_spi(Office) import ShakerMedia
import Testing

private func readSheet(_ rows: String, layout: String = "", styles: String? = nil) throws -> Spreadsheet {
    var parts = try OfficeArchive.read(Spreadsheet(sheets: [Worksheet(name: "Sales")]).xlsx())
    parts["xl/worksheets/sheet1.xml"] = Data("""
    <worksheet><sheetData>\(rows)</sheetData>\(layout)</worksheet>
    """.utf8)
    if let styles { parts["xl/styles.xml"] = Data(styles.utf8) }
    return try Spreadsheet.importingExcel(OfficeArchive.write(parts))
}

private extension Spreadsheet {
    func reported(_ issue: String, at location: String) -> Bool {
        warnings.contains { $0.lowercased().contains(issue.lowercased()) && $0.contains(location) }
    }
}

@Test(arguments: ["VLOOKUP(A1,D:E,2,FALSE)", "TaxRate*A1", "SUM(SalesTable[Amount])", "IV1+7"])
func excelKeepsEachCacheWhenSharedReferencesCannotShift(expression: String) throws {
    let book = try readSheet("""
    <row><c r="B1"><f t="shared" si="0" ref="B1:C1">\(expression)</f><v>7</v></c>
    <c r="C1" t="str"><f t="shared" si="0"/><v>Pending</v></c><c><v>9</v></c></row>
    """)
    #expect(try book.calculated().value(sheet: 0, address: "B1") == .number(7))
    #expect(book.sheets[0].cell(at: "C1")?.content == .text("Pending"))
    #expect(book.sheets[0].cell(at: "D1")?.content == .number(9))
    #expect(book.reported("shared formula", at: "Sales!C1"))
    // The original formula is retained in Swift. Excel exports cannot
    // carry the table, defined name or unsupported whole-column lookup.
    #expect(try Spreadsheet(swiftSource: book.swiftSource()) == book)
    let exported = try Spreadsheet.importingExcel(book.xlsx())
    if expression == "IV1+7" {
        #expect(book.excelExportWarning == nil)
        #expect(exported == book)
    } else {
        #expect(book.excelExportWarning?.contains("Sales!B1") == true)
        #expect(exported.sheets[0].cells.map(\.content) == [.number(7), .text("Pending"), .number(9)])
        #expect(exported.warnings == book.warnings)
    }
}

@Test(arguments: ["FILTER", "UNIQUE", "SORT"])
func excelUsesSavedArrayResultsWithoutRecalculatingAScalar(function: String) throws {
    let book = try readSheet("""
    <row><c r="B1"><f t="array" ref="B1:B2">_xlfn.\(function)(A1:A2)</f><v>12</v></c>
    <c t="b"><f t="dataTable" ref="C1:C2" r1="A1"/><v>1</v></c></row>
    <row><c r="B2"><v>24</v></c><c t="e"><v>#N/A</v></c></row>
    """)
    #expect(book.sheets[0].cells.map(\.content) == [.number(12), .boolean(true), .number(24), .error("#N/A")])
    #expect(book.reported("array", at: "Sales!B1"))
    #expect(book.reported("data table", at: "Sales!C1"))
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}

@Test func excelExplainsUnavailableArrayResults() throws {
    let book = try readSheet(#"<row><c><f t="array" ref="A1:A2">BAD()</f></c></row>"#)
    #expect(book.sheets[0].cell(at: "A1")?.content == .blank)
    #expect(book.reported("no saved", at: "Sales!A1"))
}

@Test func excelKeepsResultsForOversizedFormulasWithoutCopyingThem() throws {
    let long = String(repeating: "1+", count: 2048) + "1"
    let book = try readSheet("""
    <row><c><f>\(long)</f><v>2049</v></c><c><f t="shared" si="3" ref="B1:C1">\(long)</f><v>2049</v></c>
    <c><f t="shared" si="3"/><v>2049</v></c></row>
    """)
    #expect(book.sheets[0].cells.map(\.content) == Array(repeating: .number(2049), count: 3))
    #expect(book.reported("formula", at: "Sales!A1"))
    #expect(book.reported("shared formula", at: "Sales!C1"))
}

@Test func excelSkipsChartSheetsAndRetainsWorksheets() throws {
    func read(_ sheets: [Worksheet]) throws -> Spreadsheet {
        var parts = try OfficeArchive.read(Spreadsheet(sheets: sheets).xlsx())
        let path = "xl/_rels/workbook.xml.rels"
        let original = String(decoding: try #require(parts[path]), as: UTF8.self)
        let xml = original.replacingOccurrences(of: #"/worksheet" Target="worksheets/sheet1.xml"#,
                                               with: #"/chartsheet" Target="chartsheets/sheet1.xml"#)
        try #require(original != xml)
        parts[path] = Data(xml.utf8)
        parts.removeValue(forKey: "xl/worksheets/sheet1.xml")
        parts["xl/chartsheets/sheet1.xml"] = Data("<chartsheet/>".utf8)
        return try Spreadsheet.importingExcel(OfficeArchive.write(parts))
    }
    let chart = Worksheet(name: "Overview")
    let data = Worksheet(name: "Sales", cells: [SheetCell("B2", .number(42))])
    let book = try read([chart, data])
    #expect(book.sheets == [data])
    #expect(book.reported("chart", at: "Overview"))
    #expect(throws: (any Error).self) { try read([chart]) }
}

@Test func excelSkipsDecorativeRowsOutOfBounds() throws {
    let book = try readSheet(#"<row><c><v>2</v></c></row><row r="1048576" ht="24" customHeight="1"/>"#)
    #expect(book.sheets[0].cell(at: "A1")?.content == .number(2))
    #expect(book.reported("row", at: "1048576"))
}

@Test func excelSkipsExcessHeightsAndWidthsWithoutLosingCells() throws {
    let sheets = (1...3).map { Worksheet(name: "Sheet\($0)") }
    var parts = try OfficeArchive.read(Spreadsheet(sheets: sheets).xlsx())
    let rows = String(repeating: #"<row ht="16"/>"#, count: 10_000)
    for i in 1...2 { parts["xl/worksheets/sheet\(i).xml"] = Data("<worksheet><sheetData>\(rows)</sheetData></worksheet>".utf8) }
    parts["xl/worksheets/sheet3.xml"] = Data("""
    <worksheet><cols><col min="1" max="3" width="20"/></cols>
    <sheetData><row ht="24"><c><v>23</v></c></row></sheetData></worksheet>
    """.utf8)
    let limited = try Spreadsheet.importingExcel(OfficeArchive.write(parts))
    #expect(limited.sheets[2].cell(at: "A1")?.content == .number(23))
    #expect(limited.reported("width", at: "Sheet3"))
    #expect(limited.reported("height", at: "Sheet3"))
}

@Test func excelKeepsDataAndOnlyCompatibleMerges() throws {
    let ranges = ["A1:B2", "B2:C3", "D1:E1", "F1:F1", "G1", "J1:XFD1", "H1:I1"]
    let layout = "<mergeCells>" + ranges.map { #"<mergeCell ref="\#($0)"/>"# }.joined() + "</mergeCells>"
    let book = try readSheet(#"<row><c><v>1</v></c><c r="D1"><v>2</v></c><c><v>3</v></c></row>"#, layout: layout)
    #expect(book.sheets[0].mergedCells == ["A1:B2", "H1:I1"])
    #expect(book.sheets[0].cells.map(\.content) == [.number(1), .number(2), .number(3)])
    for ref in ranges.dropFirst().dropLast() { #expect(book.reported("merge", at: "Sales!\(ref)")) }
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}

@Test func excelLimitsMergesAndNoticesInsteadOfDiscardingTheSheet() throws {
    let ranges = (1...500).map { #"<mergeCell ref="A\#($0):B\#($0)"/>"# }.joined()
    let book = try readSheet(#"<row r="500"><c><v>42</v></c></row>"#, layout: "<mergeCells>\(ranges)</mergeCells>")
    #expect(book.sheets[0].mergedCells.count == 256)
    #expect(book.sheets[0].cell(at: "A500")?.content == .number(42))
    #expect(book.reported("merge", at: "Sales!A257:B257"))
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}

@Test func excelRemovesOnlyUnsupportedEscapedControls() throws {
    let book = try readSheet("""
    <row><c t="inlineStr"><is><r><t>A_x0007_B_x000B_C_x000A_</t></r></is></c>
    <c t="str"><v>_x005F_x0007_</v></c></row>
    """)
    #expect(book.sheets[0].cells.map(\.content) == [.text("ABC\n"), .text("_x0007_")])
    #expect(book.reported("control", at: "Sales!A1"))
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}

@Test func excelLeavesSignsInsideLiteralRichTextEscapesAlone() throws {
    let book = try readSheet(#"<row><c t="inlineStr"><is><r><t>_x+041_ _x0041_</t></r></is></c></row>"#)
    #expect(book.sheets[0].cell(at: "A1")?.content == .text("_x+041_ A"))
}

@Test func excelNamesUnsupportedStyleDetailsAtTheirCells() throws {
    let styles = """
    <styleSheet><fonts><font/><font><name val="Aptos"/><u val="single"/><strike/></font></fonts>
    <cellXfs><xf/><xf fontId="1" numFmtId="41"/><xf numFmtId="43"/></cellXfs></styleSheet>
    """
    let book = try readSheet(#"<row><c s="1"><v>12</v></c><c s="2"><v>7.25</v></c></row>"#, styles: styles)
    for term in ["underline", "strike", "font", "41"] { #expect(book.reported(term, at: "Sales!A1")) }
    #expect(book.reported("43", at: "Sales!B1"))
    #expect(book.sheets[0].cells.map(\.content) == [.number(12), .number(7.25)])
}

@Test func excelNamesTheCellThatExceedsActualDataLimits() throws {
    for (ref, row, text) in [("C10001", 10001, "x"), ("IW10", 10, "y"), ("D9", 9, String(repeating: "x", count: 32_768))] {
        do {
            _ = try readSheet(#"<row r="\#(row)"><c r="\#(ref)" t="str"><v>\#(text)</v></c></row>"#)
            Issue.record("Imported out-of-bounds data at \(ref)")
        } catch {
            #expect(error.localizedDescription.contains("Sales!\(ref)"))
        }
    }
}

@Test func excelReportsSharedStringLossesAtCellsUsingTheString() throws {
    var parts = try OfficeArchive.read(Spreadsheet().xlsx())
    let path = "xl/_rels/workbook.xml.rels"
    let links = String(decoding: try #require(parts[path]), as: UTF8.self)
    let additional = #"<Relationship Id="text" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/>"#
    parts[path] = Data(links.replacingOccurrences(of: "</Relationships>", with: additional + "</Relationships>").utf8)
    parts["xl/sharedStrings.xml"] = Data("""
    <sst><si><r><rPr><rFont val="Aptos"/><u/><strike/></rPr><t>_x+041__x0007_</t></r></si></sst>
    """.utf8)
    parts["xl/worksheets/sheet1.xml"] = Data("""
    <worksheet><sheetData><row><c t="s"><v>0</v></c><c t="s"><v>0</v></c></row></sheetData></worksheet>
    """.utf8)
    let book = try Spreadsheet.importingExcel(OfficeArchive.write(parts))
    #expect(book.sheets[0].cells.map(\.content) == [.text("_x+041_"), .text("_x+041_")])
    for term in ["underline", "strike", "font", "control"] {
        for cell in ["A1", "B1"] { #expect(book.reported(term, at: "Sheet1!\(cell)")) }
    }
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}

@Test func excelIdentifiesTheFirstExcessCellEvenWithImplicitAddresses() throws {
    let row = "<row>" + String(repeating: "<c/>", count: 10) + "</row>"
    do {
        _ = try readSheet(String(repeating: row, count: 2001))
        Issue.record("Imported excess cells")
    } catch {
        #expect(error.localizedDescription.contains("Sales!A2001"))
    }
}

@Test func excelKeepsElapsedTimeAsDayCountsWithoutWrappingAtMidnight() throws {
    let codes = ["[h]:mm:ss", "[HH]:mm", "[m]:ss", "[mm]", "[s]", "[ss].00", #""[h]" hh:mm:ss"#]
    let formats = codes.enumerated().map { index, code in
        #"<numFmt numFmtId="\#(164 + index)" formatCode="\#(OfficeXML.escape(code))"/>"#
    }.joined()
    let ids = [46] + codes.indices.map { 164 + $0 } + [45, 47]
    let records = ids.map { #"<xf numFmtId="\#($0)"/>"# }.joined()
    let styles = "<styleSheet><numFmts>\(formats)</numFmts><cellXfs>\(records)</cellXfs></styleSheet>"
    let cells = ids.indices.map { #"<c s="\#($0)"><v>1.5</v></c>"# }.joined()
    let book = try readSheet("<row>\(cells)</row>", styles: styles)
    for cell in book.sheets[0].cells.prefix(7) {
        #expect(cell.content == .number(1.5))
        #expect(cell.style.format == .general)
        #expect(cell.style.formatted(.number(1.5)) == "1.5")
        #expect(book.reported("elapsed", at: "Sales!" + cell.address))
    }
    // A quoted [h] is a literal. Built-in clock formats 45 and 47 stay times.
    #expect(book.sheets[0].cells.suffix(3).allSatisfy { $0.style.format == .time })
    #expect(book.warnings.contains { $0.contains("day counts") })
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}
