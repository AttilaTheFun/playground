import Foundation

extension ExcelReader {
    func worksheet(_ page: OfficeXML, name: String, date1904: Bool) throws -> Worksheet {
        var sheet = Worksheet(name: name)
        let ignored = ["drawing", "legacyDrawing", "picture", "conditionalFormatting", "tableParts",
                       "dataValidations", "autoFilter", "sheetProtection", "oleObjects"]
        if page.children.contains(where: { ignored.contains($0.name) }) {
            report("Drawings, comments, filters, rules and protection settings are omitted.", at: name)
        }
        if page.sheetChild("headerFooter") != nil || page.sheetChild("legacyDrawingHF") != nil {
            report("Printed headers and footers are omitted.", at: name)
        }
        if page.children.contains(where: { ["pageMargins", "printOptions", "pageSetup", "rowBreaks", "colBreaks"].contains($0.name) }) {
            report("Page margins and other print settings are omitted.", at: name)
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
            } else { report("Split panes are omitted.", at: name) }
        }
        for col in page.sheetChild("cols")?.children ?? [] where col.name == "col" {
            if col.sheetFlag("hidden") { report("Hidden columns are visible.", at: name) }
            if col.attributes["style"] != nil { report("Column styles are omitted.", at: name) }
            guard let width = col.attributes["width"] else { continue }
            let minCol = try col.sheetIndex("min"), maxCol = try col.sheetIndex("max")
            guard minCol >= 1, minCol <= maxCol, maxCol <= 16_384, let w = SheetCell.Content.decimal(width), w >= 0
            else { throw SpreadsheetFailure.style }
            if maxCol > Spreadsheet.columnLimit { report("Column widths beyond column IV are omitted.", at: name) }
            if minCol > Spreadsheet.columnLimit { continue }
            let size = min(1024, max(1, w * 5.25))
            if w * 5.25 != size { report("Column width was adjusted to fit.", at: name + "!" + SheetAddress.columnName(minCol)) }
            for i in minCol...min(maxCol, Spreadsheet.columnLimit) {
                if sheet.columnWidths[i] == nil {
                    guard remainingSizes > 0 else {
                        report("Column widths beyond the size limit were omitted.", at: name + "!" + SheetAddress.columnName(i))
                        break
                    }
                    remainingSizes -= 1
                }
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
            let location = excessCell(in: rows).map { " The first excess cell is \(name)!\($0)." } ?? ""
            throw SpreadsheetFileFailure.unsupported(
                "Worksheet \(name) has \(officeCount(count)) cells\(previous). Keep up to \(officeCount(Spreadsheet.cellLimit)) across all sheets, including formatted blanks." + location
            )
        }
        remainingCells -= count
        var sharedFormulas = [Int: SharedFormula]()
        var previous = 0
        for row in rows.children where row.name == "row" {
            let r = try row.sheetIndex("r", default: previous + 1)
            guard r > previous, r <= 1_048_576 else { throw SpreadsheetFailure.address }
            previous = r
            if r > Spreadsheet.rowLimit {
                if let cell = row.sheetChild("c") {
                    let address = cell.attributes["r"] ?? "A\(r)"
                    throw outsideGrid(name, address: address)
                }
                report("Empty row outside the grid was omitted.", at: "\(name)!\(r)")
                continue
            }
            if row.sheetFlag("hidden") { report("Hidden rows are visible.", at: "\(name)!\(r)") }
            if row.attributes["s"] != nil { report("Row styles are omitted.", at: "\(name)!\(r)") }
            if let height = row.attributes["ht"] {
                guard let h = SheetCell.Content.decimal(height), h >= 0 else { throw SpreadsheetFailure.style }
                if remainingSizes > 0 {
                    remainingSizes -= 1
                    sheet.rowHeights[r] = min(409, max(1, h))
                    if h != sheet.rowHeights[r] { report("Row height was adjusted to fit.", at: "\(name)!\(r)") }
                } else {
                    report("Row heights beyond the size limit were omitted.", at: "\(name)!\(r)")
                }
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
                guard let point = SheetAddress(address) else { throw outsideGrid(name, address: address) }
                guard point.row == r, point.column > column else { throw SpreadsheetFailure.address }
                column = point.column
                let style = try item.sheetIndex("s", default: 0)
                guard styles.indices.contains(style) else { throw SpreadsheetFailure.style }
                let location = name + "!" + point.name
                for issue in styles[style].omissions { report(issue, at: location) }
                var formatting = styles[style].style
                var content = try literal(item, style: &formatting, date1904: date1904, at: location)
                if let formula = item.sheetChild("f") {
                    content = try expression(formula, saved: content, at: location, point: point, shared: &sharedFormulas)
                }
                sheet.cells.append(SheetCell(point.name, content, style: formatting))
            }
        }
        return sheet
    }

    // Compute a location only on failed preflight. Consecutive rows and cells
    // may omit their addresses even in a sparse worksheet.
    private func excessCell(in rows: OfficeXML) -> String? {
        var previous = 0, count = 0
        for row in rows.children where row.name == "row" {
            guard let r = try? row.sheetIndex("r", default: previous + 1), r <= 1_048_576 else { return nil }
            previous = r
            var column = 0
            for item in row.children where item.name == "c" {
                if let ref = item.attributes["r"] {
                    guard let point = SheetAddress(ref) else { return nil }
                    column = point.column
                } else { column += 1 }
                if count == remainingCells {
                    let address = SheetAddress(row: r, column: column).name
                    return address.isEmpty ? nil : address
                }
                count += 1
            }
        }
        return nil
    }

    private func outsideGrid(_ sheet: String, address: String) -> SpreadsheetFileFailure {
        let cell = address.isEmpty || address.utf8.count > 10 ? sheet : sheet + "!" + address
        return .unsupported("Cell outside the supported grid at \(cell). Keep data within A1 to IV10000.")
    }

    // A merge must never hide data. Read cells and links first, then check
    // only the sparse records, even when the requested merge spans a full sheet.
    func applyMerges(_ merges: OfficeXML, to sheet: inout Worksheet) {
        let occupied = sheet.cells.compactMap { cell in
            cell.content == .blank && cell.link == nil ? nil : SheetAddress(cell.address)
        }
        var accepted = [SheetRectangle]()
        var count = 0
        for node in merges.children where node.name == "mergeCell" {
            count += 1
            let ref = node.attributes["ref"] ?? ""
            let location = ref.isEmpty || ref.utf8.count > 21 ? sheet.name : sheet.name + "!" + ref
            guard count <= 256 else {
                report("Merges beyond the first 256 were omitted.", at: location)
                break
            }
            guard ref.utf8.count <= 17, let range = try? SheetRectangle(ref) else {
                report("Invalid or out-of-grid merge omitted.", at: location)
                continue
            }
            if accepted.contains(where: range.overlaps) {
                report("Overlapping merge omitted.", at: location)
            } else if occupied.contains(where: { $0 != range.start && range.contains($0) }) {
                report("Merge omitted to keep cell data or links visible.", at: location)
            } else {
                accepted.append(range)
                sheet.mergedCells.append(range.name)
            }
        }
    }

    private func literal(_ item: OfficeXML, style: inout SheetStyle, date1904: Bool,
                         at location: String) throws -> SheetCell.Content {
        let type = item.attributes["t"] ?? "n"
        let value = item.sheetChild("v")?.text
        let label: Label
        if type == "inlineStr", let inline = item.sheetChild("is") {
            label = try richText(inline, at: location)
        } else if let value {
            switch type {
            case "s":
                guard let index = Int(value), shared.indices.contains(index) else { throw SpreadsheetFileFailure.workbook }
                label = shared[index]
            case "str": label = try Label(ExcelText.decode(value))
            case "d":
                if let (serial, format) = SheetStyle.isoSerial(value, date1904: date1904) {
                    if style.format == .general { style.format = format }
                    return .number(serial)
                }
                report("ISO dates or times outside this workbook’s calendar were kept as text.", at: location)
                label = Label(value)
            case "e":
                try consume(value, at: location, limit: 128)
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
        for issue in label.omissions { report(issue, at: location) }
        try consume(label.text, at: location)
        return .text(label.text)
    }

    private struct SharedFormula {
        let start: SheetAddress
        let source: String
        let parsed: SheetFormula?
    }

    private func expression(_ formula: OfficeXML, saved: SheetCell.Content, at location: String, point: SheetAddress,
                            shared: inout [Int: SharedFormula]) throws -> SheetCell.Content {
        func fallback(_ kind: String) -> SheetCell.Content {
            let result = saved == .blank ? "There was no saved result." : "The saved value was kept."
            report("\(kind) omitted. \(result)", at: location)
            return saved
        }
        var source = "=" + formula.text
        switch formula.attributes["t"] ?? "normal" {
        case "normal": break
        case "shared":
            let id = try formula.sheetIndex("si")
            if formula.text.isEmpty {
                guard let original = shared[id] else { throw SpreadsheetFileFailure.workbook }
                guard let translated = try? translate(original, to: point) else {
                    return fallback("Unsupported shared formula")
                }
                source = translated
            } else {
                guard shared[id] == nil else { throw SpreadsheetFileFailure.workbook }
                let parsed = source.utf8.count <= Spreadsheet.formulaLimit ? try? SheetFormula(source) : nil
                shared[id] = SharedFormula(start: point, source: source, parsed: parsed)
            }
        case "array": return fallback("Array formula")
        case "dataTable": return fallback("Data table formula")
        default: return fallback("Unsupported formula group")
        }
        guard source.utf8.count <= Spreadsheet.formulaLimit else {
            return fallback("Formula over 4,096 bytes")
        }
        try consume(source, at: location, limit: Spreadsheet.formulaLimit)
        // An empty numeric <v/> is not a result. A typed string can cache empty text.
        return .formula(source, cached: saved == .blank ? nil : saved.literal)
    }

    // Expand shared formulas only when every referenced coordinate is
    // understood. A dollar sign pins its own axis during this copy operation.
    private func translate(_ original: SharedFormula, to: SheetAddress) throws -> String {
        guard let parsed = original.parsed else { throw SpreadsheetFailure.referenceEdit }
        let from = original.start
        let bytes = Array(original.source.utf8)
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
