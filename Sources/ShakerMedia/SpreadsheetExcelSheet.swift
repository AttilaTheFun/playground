import Foundation

extension ExcelReader {
    func worksheet(_ page: OfficeXML, name: String, date1904: Bool) throws -> Worksheet {
        var sheet = Worksheet(name: name)
        let ignored = ["drawing", "legacyDrawing", "picture", "conditionalFormatting", "tableParts",
                       "dataValidations", "autoFilter", "sheetProtection", "oleObjects"]
        if page.children.contains(where: { ignored.contains($0.name) }) {
            warn("Drawings, comments, filters, rules and protection settings are omitted.")
        }
        if page.sheetChild("headerFooter") != nil || page.sheetChild("legacyDrawingHF") != nil {
            warn("Printed headers and footers are omitted.")
        }
        if page.children.contains(where: { ["pageMargins", "printOptions", "pageSetup", "rowBreaks", "colBreaks"].contains($0.name) }) {
            warn("Page margins and other print settings are omitted.")
        }
        if let pane = page.sheetChild("sheetViews")?.sheetChild("sheetView")?.sheetChild("pane") {
            if ["frozen", "frozenSplit"].contains(pane.attributes["state"]) {
                func split(_ key: String, limit: Int) throws -> Int {
                    guard let text = pane.attributes[key] else { return 0 }
                    guard let n = SheetCell.Content.decimal(text), n >= 0, n < Double(limit), n == n.rounded()
                    else { throw SpreadsheetFailure.style }
                    return Int(n)
                }
                sheet.frozenRows = try split("ySplit", limit: Spreadsheet.rowLimit)
                sheet.frozenColumns = try split("xSplit", limit: Spreadsheet.columnLimit)
            } else { warn("Split panes are omitted.") }
        }
        for node in page.sheetChild("mergeCells")?.children ?? [] where node.name == "mergeCell" {
            guard let range = node.attributes["ref"], range.utf8.count <= 17, sheet.mergedCells.count < 256
            else { throw SpreadsheetFailure.merge }
            sheet.mergedCells.append(try SheetRectangle(range).name)
        }
        for col in page.sheetChild("cols")?.children ?? [] where col.name == "col" {
            if col.sheetFlag("hidden") { warn("Hidden rows and columns are visible.") }
            if col.attributes["style"] != nil { warn("Row and column styles are omitted.") }
            guard let width = col.attributes["width"] else { continue }
            let minCol = try col.sheetIndex("min"), maxCol = try col.sheetIndex("max")
            guard minCol >= 1, minCol <= maxCol, maxCol <= 16_384, let w = SheetCell.Content.decimal(width), w >= 0
            else { throw SpreadsheetFailure.style }
            if maxCol > Spreadsheet.columnLimit { warn("Column widths beyond column IV are omitted.") }
            if minCol > Spreadsheet.columnLimit { continue }
            let size = min(1024, max(1, w * 5.25))
            if w * 5.25 != size { warn("Some column widths or row heights were adjusted to fit.") }
            for i in minCol...min(maxCol, Spreadsheet.columnLimit) {
                guard remainingSizes > 0 else { throw SpreadsheetFileFailure.size }
                remainingSizes -= 1
                sheet.columnWidths[i] = abs(size.rounded() - size) < 0.0000001 ? size.rounded() : size
            }
        }
        guard let rows = page.sheetChild("sheetData") else { throw SpreadsheetFileFailure.workbook }
        // Count actual cell records, not the rectangular extent of a sparse
        // worksheet. Reject the whole sheet before converting any of them.
        var count = 0
        for row in rows.children where row.name == "row" {
            for item in row.children where item.name == "c" { count += 1 }
        }
        guard count <= remainingCells else {
            let earlier = Spreadsheet.cellLimit - remainingCells
            let previous = earlier == 0 ? "" : " plus \(officeCount(earlier)) on earlier sheets"
            throw SpreadsheetFileFailure.unsupported(
                "This worksheet has \(officeCount(count)) cells\(previous). Keep up to \(officeCount(Spreadsheet.cellLimit)) across all sheets, including formatted blanks."
            )
        }
        remainingCells -= count
        var sharedFormulas = [Int: (SheetAddress, String)]()
        var previous = 0
        for row in rows.children where row.name == "row" {
            let r = try row.sheetIndex("r", default: previous + 1)
            guard r > previous, r <= Spreadsheet.rowLimit else { throw SpreadsheetFailure.address }
            previous = r
            if row.sheetFlag("hidden") { warn("Hidden rows and columns are visible.") }
            if row.attributes["s"] != nil { warn("Row and column styles are omitted.") }
            if let height = row.attributes["ht"] {
                guard remainingSizes > 0, let h = SheetCell.Content.decimal(height), h >= 0 else { throw SpreadsheetFailure.style }
                remainingSizes -= 1
                sheet.rowHeights[r] = min(409, max(1, h))
                if h != sheet.rowHeights[r] { warn("Some column widths or row heights were adjusted to fit.") }
            }
            var column = 0
            for item in row.children where item.name == "c" {
                var seen = Set<String>()
                for node in item.children where ["v", "f", "is"].contains(node.name) {
                    guard seen.insert(node.name).inserted else { throw SpreadsheetFileFailure.workbook }
                }
                if seen.contains("is") && (seen.count > 1 || item.attributes["t"] != "inlineStr") {
                    throw SpreadsheetFileFailure.workbook
                }
                let address = item.attributes["r"] ?? SheetAddress(row: r, column: column + 1).name
                guard let point = SheetAddress(address), point.row == r, point.column > column else { throw SpreadsheetFailure.address }
                column = point.column
                let style = try item.sheetIndex("s", default: 0)
                guard styles.indices.contains(style) else { throw SpreadsheetFailure.style }
                let content: SheetCell.Content
                var formatting = styles[style]
                let raw = try literal(item, style: &formatting, date1904: date1904)
                if let formula = item.sheetChild("f") {
                    var source = "=" + formula.text
                    switch formula.attributes["t"] ?? "normal" {
                    case "normal": break
                    case "shared":
                        let id = try formula.sheetIndex("si")
                        if formula.text.isEmpty {
                            guard let (start, original) = sharedFormulas[id] else { throw SpreadsheetFileFailure.workbook }
                            source = try translate(original, from: start, to: point)
                        } else {
                            guard sharedFormulas[id] == nil else { throw SpreadsheetFileFailure.workbook }
                            sharedFormulas[id] = (point, source)
                        }
                    case "array":
                        guard formula.attributes["ref"] == point.name else {
                            throw SpreadsheetFileFailure.unsupported("Multi-cell array formulas cannot be imported safely.")
                        }
                        warn("Single-cell array formulas are kept as regular formulas.")
                    default: throw SpreadsheetFileFailure.unsupported("This workbook contains unsupported formula groups.")
                    }
                    try consume(source, limit: Spreadsheet.formulaLimit)
                    // Some writers emit an empty numeric <v/> before the first
                    // calculation. Only a typed string can cache empty text.
                    content = .formula(source, cached: raw == .blank ? nil : raw.literal)
                } else { content = raw }
                sheet.cells.append(SheetCell(point.name, content, style: formatting))
            }
        }
        return sheet
    }

    private func literal(_ item: OfficeXML, style: inout SheetStyle, date1904: Bool) throws -> SheetCell.Content {
        let type = item.attributes["t"] ?? "n"
        let value = item.sheetChild("v")?.text
        let text: String
        if type == "inlineStr", let inline = item.sheetChild("is") {
            text = try richText(inline)
        } else if let value {
            switch type {
            case "s":
                guard let index = Int(value), shared.indices.contains(index) else { throw SpreadsheetFileFailure.workbook }
                text = shared[index]
            case "str": text = try ExcelText.decode(value)
            case "d":
                if let (serial, format) = SheetStyle.isoSerial(value, date1904: date1904) {
                    if style.format == .general { style.format = format }
                    return .number(serial)
                }
                warn("Some ISO dates or times could not be represented in this workbook and were kept as text.")
                text = value
            case "e":
                try consume(value, limit: 128)
                return .error(value)
            case "b":
                if value == "1" || value == "true" { return .boolean(true) }
                if value == "0" || value == "false" { return .boolean(false) }
                throw SpreadsheetFileFailure.workbook
            case "n":
                if value.isEmpty { return .blank }
                guard let n = SheetCell.Content.decimal(value) else { throw SpreadsheetFailure.number }
                return .number(n)
            default: throw SpreadsheetFileFailure.workbook
            }
        } else { return .blank }
        try consume(text)
        return .text(text)
    }

    // Expand shared formulas only when every referenced coordinate is
    // understood. A dollar sign pins its own axis during this copy operation.
    private func translate(_ source: String, from: SheetAddress, to: SheetAddress) throws -> String {
        guard let parsed = try? SheetFormula(source) else { throw SpreadsheetFailure.referenceEdit }
        let bytes = Array(source.utf8)
        var output = [UInt8](), cursor = 0
        func shifted(_ ref: SheetFormula.Reference) throws {
            let x = ref.column, y = ref.row
            let column = ref.address.column + (bytes[x.lowerBound - 1] == 36 ? 0 : to.column - from.column)
            let row = ref.address.row + (bytes[y.lowerBound - 1] == 36 ? 0 : to.row - from.row)
            let moved = SheetAddress(row: row, column: column)
            guard !moved.name.isEmpty else { throw SpreadsheetFailure.address }
            output += bytes[cursor..<x.lowerBound]
            output += SheetAddress.columnName(column).utf8
            output += bytes[x.upperBound..<y.lowerBound]
            output += String(row).utf8
            cursor = y.upperBound
        }
        for node in parsed.nodes {
            switch node {
            case .cell(let ref): try shifted(ref)
            case .range(let start, let end):
                try shifted(start)
                try shifted(end)
            default: break
            }
        }
        output += bytes[cursor...]
        return String(decoding: output, as: UTF8.self)
    }
}
