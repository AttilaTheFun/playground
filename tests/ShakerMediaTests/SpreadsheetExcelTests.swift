import Foundation
@_spi(Office) import ShakerMedia
import Testing

private let firstSheet = "xl/worksheets/sheet1.xml"

private func exampleParts(_ contents: String) throws -> [String: Data] {
    var parts = try OfficeArchive.read(Spreadsheet().xlsx())
    parts[firstSheet] = Data("""
    <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\(contents)</worksheet>
    """.utf8)
    return parts
}

@Test func spreadsheetExcelStarterHasCurrentCachesAndNoLayoutLoss() throws {
    let book = Spreadsheet.starter
    let data = try book.xlsx()
    let parts = try OfficeArchive.read(data)
    let page = try #require(parts[firstSheet])
    #expect(String(decoding: page, as: UTF8.self).contains("<f>SUM(C2:C4)</f><v>58</v>"))
    #expect(try Spreadsheet.importingExcel(data) == book)
    #expect(try book.xlsx() == data)
    let changed = try book.setting(SheetCell("B3", .number(4)), in: 0)
    let edited = try Spreadsheet.importingExcel(changed.xlsx())
    #expect(try edited.calculated().value(sheet: 0, address: "C5") == .number(66))
}

@Test func spreadsheetWarnsBeforeDroppingExternalConnectionsAndMacros() throws {
    let clean = try Spreadsheet.starter.xlsx()
    var parts = try OfficeArchive.read(clean)
    let path = "xl/_rels/workbook.xml.rels"
    let relationships = String(decoding: try #require(parts[path]), as: UTF8.self)
    let extra = """
        <Relationship Id="extraMacro" Target="vbaProject.bin"
          Type="http://schemas.microsoft.com/office/2006/relationships/vbaProject"/>
        <Relationship Id="extraData" TargetMode="External" Target="https://example.invalid/data"
          Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/externalLink"/>
        """
    parts[path] = Data(relationships.replacingOccurrences(of: "</Relationships>", with: extra + "</Relationships>").utf8)
    parts["xl/vbaProject.bin"] = Data("OmittedProjectMarker".utf8)
    let result = try Spreadsheet.importingExcel(OfficeArchive.write(parts))
    #expect(result.warnings.contains { $0.contains("Macros") })
    #expect(result.warnings.contains { $0.contains("External links") })
    // Preserve the notices when opening the exported copy. Nothing else
    // from the extra relationships or package parts should survive.
    var expected = Spreadsheet.starter
    expected.warnings = result.warnings
    let output = try result.xlsx()
    #expect(try output == expected.xlsx())
    #expect(try Spreadsheet.importingExcel(output) == expected)
}

@Test func spreadsheetExcelPreservesStylesLiteralsErrorsAndHistoricalValues() throws {
    let style = SheetStyle(bold: true, italic: true, fontSize: 16, color: 0x123456, fill: 0xfedcba,
                           alignment: .center, format: .dateTime)
    let sheet = Worksheet(name: "One & _x0041_", cells: [
        SheetCell("A1", .text("  \"🖼\" <a> &\r\n_x000D_ \t"), style: style),
        SheetCell("A2", .number(59.25), style: style),
        SheetCell("B2", .text("=SUM(B2)")),
        SheetCell("C2", .boolean(false)),
        SheetCell("A3", .error("#DIV/0!")),
        SheetCell("B3", .formula("=ROUND(1,2)", cached: .text("_x003b_\n"))),
        SheetCell("C3", .formula("=ROUND(2,2)", cached: .error("#N/A"))),
        SheetCell("D3", .formula("=ROUND(3,2)", cached: .boolean(true))),
        SheetCell("E3", .formula("=ROUND(4,2)", cached: .number(0.5))),
        SheetCell("F3", .formula("=ROUND(5,2)")),
        SheetCell("A4", .blank, style: SheetStyle(italic: true)),
        SheetCell("B4", .text("")),
    ], columnWidths: [1: 90, 2: 120], rowHeights: [1: 28],
       mergedCells: ["A1:C1"], frozenRows: 1, frozenColumns: 2)
    let original = Spreadsheet(sheets: [sheet], warnings: ["A prior import omitted a drawing."], date1904: true)
    let first = try Spreadsheet.importingExcel(original.xlsx())
    #expect(first == original)
    let result = try first.calculated()
    #expect(result.value(sheet: 0, address: "B2") == .text("=SUM(B2)"))
    #expect(result.value(sheet: 0, address: "E3") == .number(0.5))
    #expect(result.warnings.count == 5)
    #expect(try Spreadsheet.importingExcel(first.xlsx()) == first)
}

@Test func spreadsheetExcelExpandsSharedFormulasAndKeepsRichText() throws {
    var parts = try exampleParts("""
    <sheetData>
    <row r="1"><c t="s"><v>0</v></c><c r="B1"><v>2</v></c>
    <c r="C1"><f t="shared" ref="C1:C2" si="0">$B1+B$1</f><v>4</v></c></row>
    <row r="2"><c r="B2"><v>3</v></c><c r="C2"><f t="shared" si="0"/><v>5</v></c></row>
    </sheetData><drawing/>
    """)
    let rel = "xl/_rels/workbook.xml.rels"
    let xml = try #require(parts[rel])
    let strings = #"<Relationship Id="str" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="/xl/sharedStrings.xml"/>"#
    parts[rel] = Data(String(decoding: xml, as: UTF8.self)
        .replacingOccurrences(of: "</Relationships>", with: strings + "</Relationships>").utf8)
    parts["xl/sharedStrings.xml"] = Data("<sst><si><r><t>First </t></r><r><t>_xD83D__xDC22_</t></r></si></sst>".utf8)
    let book = try Spreadsheet.importingExcel(OfficeArchive.write(parts))
    #expect(book.sheets[0].cell(at: "A1")?.content == .text("First 🐢"))
    #expect(book.sheets[0].cell(at: "C2")?.input == "=$B2+B$1")
    #expect(try book.calculated().value(sheet: 0, address: "C2") == .number(5))
    #expect(book.warnings.count == 2)
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}

@Test func spreadsheetExcelAllSupportedFormatsRoundTrip() throws {
    let cells = SheetStyle.Format.allCases.enumerated().map { i, format in
        SheetCell("A\(i + 1)", .number(0.5), style: SheetStyle(format: format))
    }
    let book = Spreadsheet(sheets: [Worksheet(name: "Types", cells: cells)])
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}

@Test func spreadsheetExcelRefusesMalformedCoordinatesCachesAndLayouts() throws {
    #expect(throws: (any Error).self) { try Spreadsheet.importingExcel(Data([1, 2, 3])) }
    for contents in [
        #"<row r="10001"><c><v>1</v></c></row>"#,
        #"<row r="1"><c r="A2"><v>1</v></c></row>"#,
        #"<row><c r="A1"/><c r="A1"/></row>"#,
        #"<row><c s="2147483648"/></row>"#,
        #"<row><c t="b"><v>2</v></c></row>"#,
        #"<row><c t="s"><v>99</v></c></row>"#,
        #"<row><c t="str"><v>_xD800_</v></c></row>"#,
        #"<row><c><f>BAD()</f><v>1e9999</v></c></row>"#,
        #"<row><c><f t="shared" si="1"/></c></row>"#,
    ] {
        let data = try OfficeArchive.write(exampleParts("<sheetData>" + contents + "</sheetData>"))
        #expect(throws: (any Error).self) { try Spreadsheet.importingExcel(data) }
    }
    for layout in [
        #"<sheetViews><sheetView><pane state="frozen" xSplit="1e123"/></sheetView></sheetViews>"#,
        #"<cols><col min="0" max="2147483647" width="12"/></cols>"#,
    ] {
        let data = try OfficeArchive.write(exampleParts(layout + "<sheetData/>"))
        #expect(throws: (any Error).self) { try Spreadsheet.importingExcel(data) }
    }
}

@Test func spreadsheetExcelRejectsExternalOrMissingWorksheet() throws {
    var parts = try exampleParts("<sheetData/>")
    let rel = "xl/_rels/workbook.xml.rels"
    let xml = try #require(parts[rel])
    parts[rel] = Data(String(decoding: xml, as: UTF8.self)
        .replacingOccurrences(of: #"Target="worksheets/sheet1.xml""#, with: #"TargetMode="External" Target="elsewhere""#).utf8)
    let data = try OfficeArchive.write(parts)
    #expect(throws: SpreadsheetFileFailure.workbook) { try Spreadsheet.importingExcel(data) }
}

@Test func spreadsheetExcelReportsOutdatedSupportedCaches() throws {
    let data = try OfficeArchive.write(exampleParts("""
    <sheetData><row><c><f>2+2</f><v>5</v></c></row></sheetData>
    """))
    let book = try Spreadsheet.importingExcel(data)
    #expect(book.warnings.count == 1)
    #expect(try book.calculated().value(sheet: 0, address: "A1") == .number(4))
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}

@Test func spreadsheetExcelDistinguishesMissingResultsFromZeroAndEmptyText() throws {
    let data = try OfficeArchive.write(exampleParts("""
    <sheetData><row>
    <c><f>2+2</f><v/></c>
    <c t="n"><f>ROUND(A1,2)</f><v></v></c>
    <c><f>ROUND(A1,2)</f><v>0</v></c>
    <c t="str"><f>ROUND(A1,2)</f><v/></c>
    </row></sheetData>
    """))
    let book = try Spreadsheet.importingExcel(data)
    let grid = try book.calculated()
    #expect(book.warnings.isEmpty)
    #expect(grid.value(sheet: 0, address: "A1") == .number(4))
    #expect(grid.value(sheet: 0, address: "B1") == .error("#NAME?"))
    #expect(grid.value(sheet: 0, address: "C1") == .number(0))
    #expect(grid.value(sheet: 0, address: "D1") == .text(""))
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}

@Test func spreadsheetExcelRefusesAmbiguousFormulaContents() throws {
    let data = try OfficeArchive.write(exampleParts("""
    <sheetData><row><c><f>2+2</f><f>1+1</f><v>5</v></c></row></sheetData>
    """))
    #expect(throws: SpreadsheetFileFailure.workbook) { try Spreadsheet.importingExcel(data) }
}

@Test func spreadsheetExcelISODatesRemainEditableAndSortableInEitherEpoch() throws {
    var parts = try exampleParts("""
    <sheetData>
    <row><c t="d"><v>1904-01-02</v></c><c t="d"><v>12:15:45.125</v></c><c><f>A1+1</f></c></row>
    <row><c t="d"><v>1904-01-01T06:30:00</v></c><c t="d"><v>2024-02-29</v></c></row>
    <row><c t="d"><v>2024-02-30</v></c><c t="d"><v>2024-02-29T12:00:00+02:00</v></c></row>
    <row><c t="d"><v>1900-03-01</v></c><c t="d"><v>1900-02-28</v></c></row>
    </sheetData>
    """)
    for alternate in [false, true] {
        if alternate { parts["xl/workbook.xml"] = try OfficeArchive.read(Spreadsheet(date1904: true).xlsx())["xl/workbook.xml"] }
        let book = try Spreadsheet.importingExcel(OfficeArchive.write(parts))
        let snapshot = try book.calculated()
        let first = alternate ? 1.0 : 1463.0
        #expect(snapshot.value(sheet: 0, address: "A1") == .number(first))
        #expect(snapshot.value(sheet: 0, address: "C1") == .number(first + 1))
        #expect(snapshot.value(sheet: 0, address: "A4") == (alternate ? .text("1900-03-01") : .number(61)))
        #expect(snapshot.value(sheet: 0, address: "B4") == (alternate ? .text("1900-02-28") : .number(59)))
        #expect(snapshot.value(sheet: 0, address: "A3") == .text("2024-02-30"))
        #expect(snapshot.value(sheet: 0, address: "B3") == .text("2024-02-29T12:00:00+02:00"))
        #expect(book.warnings.count == 1)
        for (address, expected) in [("A1", "1904-01-02"), ("B1", "12:15:45"),
                                     ("A2", "1904-01-01 06:30:00"), ("B2", "2024-02-29")] {
            let style = try #require(book.sheets[0].cell(at: address)?.style)
            #expect(style.formatted(snapshot.value(sheet: 0, address: address), date1904: alternate) == expected)
        }
        #expect(try snapshot.rowIndices(sheet: 0, rows: 1...2, sortColumn: 1) == [2, 1])
        #expect(try snapshot.rowIndices(sheet: 0, rows: 1...2, filterColumn: 1, containing: "06:30") == [2])
        let changed = try book.setting(SheetCell("A1", .number(first - 1), style: SheetStyle(format: .date)), in: 0)
        let reopened = try Spreadsheet.importingExcel(changed.xlsx())
        #expect(reopened == changed)
        #expect(try reopened.calculated().value(sheet: 0, address: "C1") == .number(first))
    }
}

@Test func spreadsheetExcelFormatsExcludeColorsConditionsAndLiteralUnits() throws {
    let formats: [(String, String)] = [
        (#"$#,##0.00;[Red]($#,##0.00)"#, "$0.25"),
        (#"[$$-409]#,##0.00"#, "$0.25"),
        (#"[Red][<0]0.00%;0.00%"#, "25.00%"),
        (#"0.00" days""#, "0.25"),
        (#"0.00\s"#, "0.25"),
        (#"[$-409]yyyy-mm-dd"T"hh:mm:ss"#, "1899-12-31 06:00:00"),
        (#"[h]:mm:ss"#, "0.25"),
    ]
    let cells = formats.indices.map { #"<c s="\#($0)"><v>0.25</v></c>"# }.joined()
    var parts = try exampleParts("<sheetData><row>\(cells)</row></sheetData>")
    let codes = formats.enumerated().map { i, entry in
        #"<numFmt numFmtId="\#(164+i)" formatCode="\#(OfficeXML.escape(entry.0))"/>"#
    }.joined()
    let xfs = formats.indices.map { #"<xf numFmtId="\#(164+$0)"/>"# }.joined()
    parts["xl/styles.xml"] = Data("<styleSheet><numFmts>\(codes)</numFmts><cellXfs>\(xfs)</cellXfs></styleSheet>".utf8)
    let book = try Spreadsheet.importingExcel(OfficeArchive.write(parts))
    #expect(book.sheets[0].cells.map { $0.style.formatted(.number(0.25)) } == formats.map { $0.1 })
    #expect(book.warnings.contains { $0.contains("day counts") && $0.contains("Sheet1!G1") })
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}

@Test func spreadsheetRetainsSavedValuesForExcelRangesBeyondTheGrid() throws {
    let parts = try exampleParts("""
    <sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>Title</t></is></c></row><row r="2">
    <c r="A2"><v>73</v></c>
    <c r="B2"><f>SUM(A2:A1048576)</f><v>73</v></c>
    <c r="C2"><f>$xfd$1048576</f><v>12</v></c>
    <c r="D2"><f>B2+1</f><v>74</v></c>
    </row></sheetData>
    """)
    let original = try Spreadsheet.importingExcel(OfficeArchive.write(parts))
    let edited = try original.setting(SheetCell("A1", .text("Label")), in: 0)
    let saved = try Spreadsheet(swiftSource: edited.swiftSource())
    let result = try saved.calculated()
    #expect(result.cell(sheet: 0, address: "B2")?.input == "=SUM(A2:A1048576)")
    for (address, number) in [("B2", 73.0), ("C2", 12), ("D2", 74)] {
        #expect(result.value(sheet: 0, address: address) == .number(number))
        #expect(result.warning(sheet: 0, address: address)?.contains("saved value") == true)
    }
    #expect(try saved.delimited(sheet: 0) == Data("Label,,,\r\n73,73,12,74\r\n".utf8))
    #expect(try saved.delimited(sheet: 0, delimiter: "\t") == Data("Label\t\t\t\r\n73\t73\t12\t74\r\n".utf8))
    #expect(try Spreadsheet.importingExcel(saved.xlsx()) == saved)
}

@Test func spreadsheetDefinedNamesEndingInDigitsKeepTheirSavedResults() throws {
    var parts = try exampleParts("""
    <sheetData><row r="1">
    <c r="A1"><v>45</v></c>
    <c r="B1"><f>Amount2025</f><v>45</v></c>
    <c r="C1"><f>SUM(Amount2025,5)</f><v>50</v></c>
    <c r="D1"><f>B1+1</f><v>46</v></c>
    <c r="E1"><f>Amount2025</f></c>
    </row></sheetData>
    """)
    let xml = try #require(parts["xl/workbook.xml"])
    let names = #"<definedNames><definedName name="Amount2025">Sheet1!$A$1</definedName></definedNames>"#
    parts["xl/workbook.xml"] = Data(String(decoding: xml, as: UTF8.self)
        .replacingOccurrences(of: "</sheets>", with: "</sheets>" + names).utf8)

    let imported = try Spreadsheet.importingExcel(OfficeArchive.write(parts))
    #expect(imported.warnings.contains { $0.contains("Named ranges") })
    // The name definition is omitted. Editing A1 cannot refresh its cache.
    let edited = try imported.setting(SheetCell("A1", .number(60)), in: 0)
    let saved = try Spreadsheet(swiftSource: edited.swiftSource())
    let grid = try saved.calculated()
    for (address, value) in [("B1", 45.0), ("C1", 50), ("D1", 46)] {
        #expect(grid.value(sheet: 0, address: address) == .number(value))
        #expect(grid.warning(sheet: 0, address: address)?.contains("saved value") == true)
    }
    #expect(grid.value(sheet: 0, address: "E1") == .error("#NAME?"))
    #expect(try saved.delimited(sheet: 0) == Data("60,45,50,46,#NAME?\r\n".utf8))
    #expect(try saved.delimited(sheet: 0, delimiter: "\t") == Data("60\t45\t50\t46\t#NAME?\r\n".utf8))
    let exported = try Spreadsheet.importingExcel(saved.xlsx())
    #expect(exported.sheets[0].cell(at: "B1")?.content == .number(45))
    #expect(exported.sheets[0].cell(at: "C1")?.content == .number(50))
    #expect(exported.sheets[0].cell(at: "D1")?.content == .formula("=B1+1"))
    #expect(exported.sheets[0].cell(at: "E1")?.content == .text("=Amount2025"))
    #expect(exported.warnings == saved.warnings)
}

@Test func spreadsheetReadsFallbackTextOnceAndReportsOmittedAnnotations() throws {
    var parts = try exampleParts("""
    <sheetData><row>
    <c t="s"><v>0</v></c>
    <c t="inlineStr"><is xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" xmlns:x="urn:new">
      <r><rPr><b/></rPr><t xml:space="preserve">Read </t></r>
      <mc:AlternateContent><mc:Choice Requires="x"><r><t>other</t></r></mc:Choice>
        <mc:Fallback><r><t>this</t></r></mc:Fallback></mc:AlternateContent>
      <rPh sb="0" eb="1"><t>reading</t></rPh>
    </is></c>
    <c t="inlineStr"><is><r><t>_x00</t></r><r><t>41_</t></r></is></c>
    </row></sheetData>
    """)
    let path = "xl/_rels/workbook.xml.rels"
    let xml = String(decoding: try #require(parts[path]), as: UTF8.self)
    let rel = #"<Relationship Id="str" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="/xl/sharedStrings.xml"/>"#
    parts[path] = Data(xml.replacingOccurrences(of: "</Relationships>", with: rel + "</Relationships>").utf8)
    parts["xl/sharedStrings.xml"] = Data("""
    <sst xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" xmlns:x="urn:new">
      <si><r><mc:AlternateContent><mc:Choice Requires="x"><t>unused</t></mc:Choice>
        <mc:Fallback><t>Label</t></mc:Fallback></mc:AlternateContent></r></si>
    </sst>
    """.utf8)
    let book = try Spreadsheet.importingExcel(OfficeArchive.write(parts))
    #expect(book.sheets[0].cell(at: "A1")?.content == .text("Label"))
    #expect(book.sheets[0].cell(at: "B1")?.content == .text("Read this"))
    #expect(book.sheets[0].cell(at: "C1")?.content == .text("_x0041_"))
    #expect(book.warnings.contains { $0.contains("plain text") })
    #expect(book.warnings.contains { $0.contains("phonetic") })
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}

@Test func spreadsheetReportsPrintLayoutAndSkipsUnknownTextWithoutInventingValues() throws {
    let parts = try exampleParts("""
    <sheetData><row><c t="inlineStr"><is><t>Base</t><extLst><ext><t>hidden</t></ext></extLst></is></c></row></sheetData>
    <pageMargins left="1" right="1" top="1" bottom="1" header="0.5" footer="0.5"/>
    <pageSetup orientation="landscape"/>
    <headerFooter><oddHeader>&amp;CHeader</oddHeader><oddFooter>&amp;LFooter</oddFooter></headerFooter>
    """)
    let book = try Spreadsheet.importingExcel(OfficeArchive.write(parts))
    #expect(book.sheets[0].cell(at: "A1")?.content == .text("Base"))
    #expect(book.warnings.contains { $0.contains("cell text") })
    #expect(book.warnings.contains { $0.contains("margins") })
    #expect(book.warnings.contains { $0.contains("headers") && $0.contains("footers") })
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
}

@Test func spreadsheetKeepsLongUTF8CellLabelsWithinTheByteLimit() throws {
    let label = String(repeating: "界", count: 10_922) + "!"
    func read(_ suffix: String) throws -> Spreadsheet {
        let parts = try exampleParts("""
        <sheetData><row><c t="inlineStr"><is><r><t>\(label)</t></r><r><t>\(suffix)</t></r></is></c></row></sheetData>
        """)
        return try Spreadsheet.importingExcel(OfficeArchive.write(parts))
    }
    let book = try read("")
    #expect(book.sheets[0].cell(at: "A1")?.input == label)
    #expect(try Spreadsheet.importingExcel(book.xlsx()) == book)
    #expect(try Spreadsheet(swiftSource: book.swiftSource()) == book)
    do {
        _ = try read("!")
        Issue.record("Accepted a label longer than 32,767 bytes")
    } catch {
        #expect(error.localizedDescription.contains("Sheet1!A1"))
        #expect(error.localizedDescription.contains("32,767"))
    }
}
