import Foundation

enum ExcelText {
    // Excel reserves literal sequences like _x000D_ in OOXML string values.
    static func encode(_ string: String) -> String {
        guard string.contains("_") else { return OfficeXML.escape(string) }
        let bytes = Array(string.utf8)
        var encoded = [UInt8]()
        for i in bytes.indices {
            if escape(bytes, i) != nil { encoded += "_x005F_".utf8 }
            else { encoded.append(bytes[i]) }
        }
        return OfficeXML.escape(String(decoding: encoded, as: UTF8.self))
    }

    static func decode(_ string: String) throws -> String {
        guard string.contains("_") else { return string }
        let bytes = Array(string.utf8)
        var units = [UInt16](), start = 0, i = 0
        while i < bytes.count {
            guard let unit = escape(bytes, i) else { i += 1; continue }
            units += String(decoding: bytes[start..<i], as: UTF8.self).utf16
            units.append(unit)
            i += 7
            start = i
        }
        units += String(decoding: bytes[start...], as: UTF8.self).utf16
        guard let result = String(validating: units, as: UTF16.self) else { throw SpreadsheetFailure.text }
        return result
    }

    private static func escape(_ bytes: [UInt8], _ i: Int) -> UInt16? {
        guard bytes[i] == 95, i + 6 < bytes.count, bytes[i + 1] == 120, bytes[i + 6] == 95 else { return nil }
        let digits = bytes[(i + 2)..<(i + 6)]
        // UInt16 also accepts signs. Excel requires four hexadecimal digits.
        guard digits.allSatisfy({ (48...57).contains($0) || (65...70).contains($0 & 0xdf) }) else { return nil }
        return UInt16(String(decoding: digits, as: UTF8.self), radix: 16)
    }
}

public extension Spreadsheet {
    /// Export standard inline strings and formula caches for readers that do
    /// not calculate. Check excelExportWarning for formulas that will be
    /// replaced with calculated values, saved values or literal text.
    func xlsx() throws -> Data {
        let snapshot = try calculated()
        var writer = ExcelWriter(snapshot: snapshot, formulas: ExcelFormulas(self, snapshot: snapshot))
        return try writer.write(self)
    }
}

private struct ExcelWriter {
    let snapshot: Spreadsheet.Calculation
    let formulas: ExcelFormulas
    var styles = [SheetStyle()]
    var ids = [SheetStyle(): 0]
    var remainingText = Spreadsheet.textLimit
    let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    let rels = "http://schemas.openxmlformats.org/package/2006/relationships"
    let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    mutating func write(_ book: Spreadsheet) throws -> Data {
        // A formula spanning many cells may repeat one long input. Budget
        // optional calculated string caches against the same import ceiling.
        for message in book.warnings { remainingText -= message.utf8.count }
        for (s, sheet) in book.sheets.enumerated() {
            remainingText -= sheet.name.utf8.count
            for cell in sheet.cells {
                remainingText -= cell.link?.utf8.count ?? 0
                switch cell.content {
                case .formula(let source, let cached):
                    // A replacement is cell content, not an optional cache.
                    // Reserve its full text before writing any live formulas.
                    let replacement = formulas.replacements[s][cell.address]
                    if replacement == nil { remainingText -= source.utf8.count }
                    switch replacement ?? cached {
                    case .text(let text), .error(let text): remainingText -= text.utf8.count
                    default: break
                    }
                case .text(let text), .error(let text): remainingText -= text.utf8.count
                default: break
                }
            }
        }
        guard remainingText >= 0 else { throw SpreadsheetFailure.text }
        let mime = "application/vnd.openxmlformats-officedocument.spreadsheetml"
        var parts = [String: Data]()
        var types = """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="/xl/workbook.xml" ContentType="\(mime).sheet.main+xml"/>
        <Override PartName="/xl/styles.xml" ContentType="\(mime).styles+xml"/>
        """
        var root = #"<Relationships xmlns="\#(rels)"><Relationship Id="rId1" Type="\#(office)/officeDocument" Target="xl/workbook.xml"/>"#
        if !book.warnings.isEmpty {
            types += #"<Override PartName="/docProps/custom.xml" ContentType="application/vnd.openxmlformats-officedocument.custom-properties+xml"/>"#
            root += #"<Relationship Id="rId2" Type="\#(office)/custom-properties" Target="docProps/custom.xml"/>"#
            var props = #"<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/custom-properties" xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">"#
            for (i, warning) in book.warnings.enumerated() {
                props += #"<property fmtid="{D5CDD505-2E9C-101B-9397-08002B2CF9AE}" pid="\#(i + 2)" name="Shaker.Spreadsheet.Warning.\#(i)"><vt:lpwstr>\#(OfficeXML.escape(warning))</vt:lpwstr></property>"#
            }
            parts["docProps/custom.xml"] = Data((props + "</Properties>").utf8)
        }
        var index = #"<workbook xmlns="\#(main)" xmlns:r="\#(office)"><workbookPr date1904="\#(book.date1904 ? 1 : 0)"/><sheets>"#
        var links = #"<Relationships xmlns="\#(rels)"><Relationship Id="styles" Type="\#(office)/styles" Target="styles.xml"/>"#
        for (s, sheet) in book.sheets.enumerated() {
            let n = s + 1
            let path = "worksheets/sheet\(n).xml"
            types += #"<Override PartName="/xl/\#(path)" ContentType="\#(mime).worksheet+xml"/>"#
            index += #"<sheet name="\#(ExcelText.encode(sheet.name))" sheetId="\#(n)" r:id="rId\#(n)"/>"#
            links += #"<Relationship Id="rId\#(n)" Type="\#(office)/worksheet" Target="\#(path)"/>"#
            parts["xl/" + path] = try page(sheet, s, parts: &parts)
        }
        parts["[Content_Types].xml"] = Data((types + "</Types>").utf8)
        parts["_rels/.rels"] = Data((root + "</Relationships>").utf8)
        parts["xl/workbook.xml"] = Data((index + "</sheets></workbook>").utf8)
        parts["xl/_rels/workbook.xml.rels"] = Data((links + "</Relationships>").utf8)
        parts["xl/styles.xml"] = Data(ExcelStyles.xml(styles).utf8)
        return try OfficeArchive.write(parts)
    }

    mutating func page(_ sheet: Worksheet, _ s: Int, parts: inout [String: Data]) throws -> Data {
        let linked = sheet.cells.contains { $0.link != nil }
        let namespace = linked ? #" xmlns:r="\#(office)""# : ""
        var xml = #"<worksheet xmlns="\#(main)"\#(namespace)>"#
        let x = sheet.frozenColumns, y = sheet.frozenRows
        if x + y > 0 {
            let first = SheetAddress(row: y + 1, column: x + 1).name
            let active = x == 0 ? "bottomLeft" : y == 0 ? "topRight" : "bottomRight"
            xml += #"<sheetViews><sheetView workbookViewId="0"><pane xSplit="\#(x)" ySplit="\#(y)" topLeftCell="\#(first)" activePane="\#(active)" state="frozen"/></sheetView></sheetViews>"#
        }
        if !sheet.columnWidths.isEmpty {
            xml += "<cols>"
            for (i, size) in sheet.columnWidths.sorted(by: { $0.key < $1.key }) {
                xml += #"<col min="\#(i)" max="\#(i)" width="\#(size / 5.25)" customWidth="1"/>"#
            }
            xml += "</cols>"
        }
        var rows = [Int: [(Int, SheetCell)]]()
        for cell in sheet.cells {
            guard let point = SheetAddress(cell.address) else { throw SpreadsheetFailure.address }
            rows[point.row, default: []].append((point.column, cell))
        }
        xml += "<sheetData>"
        for row in Set(rows.keys).union(sheet.rowHeights.keys).sorted() {
            xml += #"<row r="\#(row)""#
            if let height = sheet.rowHeights[row] { xml += #" ht="\#(height)" customHeight="1""# }
            xml += ">"
            for (_, item) in (rows[row] ?? []).sorted(by: { $0.0 < $1.0 }) {
                xml += try cell(item, s)
                guard xml.utf8.count <= Spreadsheet.sourceLimit else { throw SpreadsheetFileFailure.size }
            }
            xml += "</row>"
        }
        xml += "</sheetData>"
        if !sheet.mergedCells.isEmpty {
            xml += #"<mergeCells count="\#(sheet.mergedCells.count)">"#
            for range in try sheet.checkedMerges() { xml += #"<mergeCell ref="\#(range.name)"/>"# }
            xml += "</mergeCells>"
        }
        if linked {
            var targets = ""
            xml += "<hyperlinks>"
            for cell in sheet.cells {
                guard let link = cell.link else { continue }
                if case .cell(let location) = cell.destination {
                    xml += #"<hyperlink ref="\#(cell.address)" location="\#(ExcelText.encode(location))"/>"#
                } else {
                    let id = "link" + cell.address
                    xml += #"<hyperlink ref="\#(cell.address)" r:id="\#(id)"/>"#
                    targets += #"<Relationship Id="\#(id)" Type="\#(office)/hyperlink" Target="\#(OfficeXML.escape(link))" TargetMode="External"/>"#
                }
            }
            xml += "</hyperlinks>"
            if !targets.isEmpty {
                let relationships = #"<Relationships xmlns="\#(rels)">\#(targets)</Relationships>"#
                guard relationships.utf8.count <= Spreadsheet.sourceLimit else { throw SpreadsheetFileFailure.size }
                parts["xl/worksheets/_rels/sheet\(s + 1).xml.rels"] = Data(relationships.utf8)
            }
        }
        xml += "</worksheet>"
        guard xml.utf8.count <= Spreadsheet.sourceLimit else { throw SpreadsheetFileFailure.size }
        return Data(xml.utf8)
    }

    mutating func cell(_ cell: SheetCell, _ sheet: Int) throws -> String {
        let style = ids[cell.style] ?? styles.count
        if style == styles.count {
            guard style < ExcelStyles.limit else { throw SpreadsheetFileFailure.size }
            ids[cell.style] = style
            styles.append(cell.style)
        }
        var field = #"<c r="\#(cell.address)" s="\#(style)""#
        var formula = ""
        var value = cell.content.literal
        if case let .formula(expression, cached) = cell.content {
            if let replacement = formulas.replacements[sheet][cell.address] {
                value = replacement
            } else {
                formula = "<f>" + OfficeXML.escape(String(expression.dropFirst())) + "</f>"
                if snapshot.warning(sheet: sheet, address: cell.address) != nil { value = cached }
                else {
                    value = snapshot.value(sheet: sheet, address: cell.address)
                    if case .text(let text) = value {
                        if text.utf8.count > remainingText { value = nil }
                        else { remainingText -= text.utf8.count }
                    }
                }
            }
        }
        switch value {
        case .text(let text):
            if !formula.isEmpty {
                field += " t=\"str\">" + formula + "<v>" + ExcelText.encode(text) + "</v>"
            } else { field += " t=\"inlineStr\"><is><t xml:space=\"preserve\">" + ExcelText.encode(text) + "</t></is>" }
        case .boolean(let flag): field += " t=\"b\">" + formula + "<v>" + (flag ? "1" : "0") + "</v>"
        case .number(let number): field += ">" + formula + "<v>" + SheetValue.number(number).display + "</v>"
        case .error(let error): field += " t=\"e\">" + formula + "<v>" + OfficeXML.escape(error) + "</v>"
        case .blank: field += ">" + formula + (formula.isEmpty ? "" : "<v/>")
        case nil: field += ">" + formula
        }
        return field + "</c>"
    }
}
