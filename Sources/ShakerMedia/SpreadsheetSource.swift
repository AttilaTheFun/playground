import Foundation

public extension Spreadsheet {
    /// A workbook is literal Swift with sparse, addressed cells. Distinguish
    /// text, a typed value and an expression even when they display alike.
    func swiftSource() throws -> String {
        try validate()
        var source = """
        import ShakerEditor
        import ShakerMedia

        #Editor("Spreadsheet") {
            Spreadsheet(sheets: [

        """
        for sheet in sheets {
            source += "        Worksheet(name: \(quoted(sheet.name)), cells: [\n"
            for cell in sheet.cells {
                source += "            \(cell.swiftExpression),\n"
                guard source.utf8.count <= Self.sourceLimit else { throw MediaFailure.limit }
            }
            source += "        ]"
            for (label, sizes) in [("columnWidths", sheet.columnWidths), ("rowHeights", sheet.rowHeights)] where !sizes.isEmpty {
                let items = sizes.sorted { $0.key < $1.key }.map { "\($0.key): \(literal($0.value))" }
                source += ", \(label): [" + items.joined(separator: ", ") + "]"
            }
            if !sheet.mergedCells.isEmpty { source += ", mergedCells: [" + sheet.mergedCells.map(quoted).joined(separator: ", ") + "]" }
            if sheet.frozenRows > 0 { source += ", frozenRows: \(sheet.frozenRows)" }
            if sheet.frozenColumns > 0 { source += ", frozenColumns: \(sheet.frozenColumns)" }
            source += "),\n"
        }
        source += "    ]" + swiftWarnings(warnings)
        if date1904 { source += ", date1904: true" }
        source += ")\n}\n"
        guard source.utf8.count <= Self.sourceLimit else { throw MediaFailure.limit }
        return source
    }

    init(swiftSource: String) throws {
        self = try RecipeReader.officeSource(swiftSource, editor: "Spreadsheet") { try $0.spreadsheet() }
    }
}

private extension SheetValue {
    var swiftExpression: String {
        switch self {
        case .blank: ".blank"
        case .text(let s): ".text(\(quoted(s)))"
        case .number(let n): ".number(\(literal(n)))"
        case .boolean(let b): ".boolean(\(b))"
        case .error(let s): ".error(\(quoted(s)))"
        }
    }
}

private extension SheetCell {
    var swiftExpression: String {
        let input: String
        switch content {
        case .formula(let text, let value):
            let cache = value.map { ", cached: \($0.swiftExpression)" } ?? ""
            input = ".formula(\(quoted(text))\(cache))"
        default: input = content.literal?.swiftExpression ?? ".blank"
        }
        let formatting = style == SheetStyle() ? "" : ", style: " + style.swiftExpression
        let destination = link.map { ", link: " + quoted($0) } ?? ""
        return "SheetCell(\(quoted(address)), \(input)\(formatting)\(destination))"
    }
}

private extension SheetStyle {
    var swiftExpression: String {
        var fields = [String]()
        if bold { fields.append("bold: true") }
        if italic { fields.append("italic: true") }
        if fontSize != 11 { fields.append("fontSize: \(literal(fontSize))") }
        if color != 0 { fields.append("color: \(rgb(color))") }
        if let fill { fields.append("fill: \(rgb(fill))") }
        if alignment != .automatic { fields.append("alignment: .\(alignment.rawValue)") }
        if format != .general { fields.append("format: .\(format.rawValue)") }
        return "SheetStyle(" + fields.joined(separator: ", ") + ")"
    }
}

extension RecipeReader {
    mutating func spreadsheet() throws -> Spreadsheet {
        try expect("{")
        try expect("Spreadsheet(")
        try expect("sheets:")
        var remaining = Spreadsheet.cellLimit
        let sheets = try officeArray(limit: Spreadsheet.sheetLimit) { try $0.worksheet(budget: &remaining) }
        var book = Spreadsheet(sheets: sheets)
        try officeFields(["warnings:", "date1904:"]) { name, r in
            if name == "warnings:" { book.warnings = try r.officeWarnings() }
            else { book.date1904 = try r.officeBool() }
        }
        try expect("}")
        try book.validate()
        return book
    }

    private mutating func worksheet(budget: inout Int) throws -> Worksheet {
        try expect("Worksheet(")
        try expect("name:")
        var sheet = Worksheet(name: try officeString())
        let labels = ["cells:", "columnWidths:", "rowHeights:", "mergedCells:", "frozenRows:", "frozenColumns:"]
        try officeFields(labels) { label, r in
            switch label {
            case "cells:":
                sheet.cells = try r.officeArray(limit: budget) { try $0.sheetCell() }
                budget -= sheet.cells.count
            case "columnWidths:": sheet.columnWidths = try r.sheetSizes(limit: Spreadsheet.columnLimit)
            case "rowHeights:": sheet.rowHeights = try r.sheetSizes(limit: Spreadsheet.rowLimit)
            case "mergedCells:": sheet.mergedCells = try r.officeArray(limit: Spreadsheet.cellLimit) { try $0.officeString(limit: 32) }
            case "frozenRows:": sheet.frozenRows = try r.number()
            case "frozenColumns:": sheet.frozenColumns = try r.number()
            default: throw MediaFailure.invalidSource
            }
        }
        return sheet
    }

    private mutating func sheetSizes(limit: Int) throws -> [Int: Double] {
        try expect("[")
        if take(":") { try expect("]"); return [:] }
        var values = [Int: Double]()
        repeat {
            let key: Int = try number()
            try expect(":")
            guard values.count < limit, values[key] == nil else { throw SpreadsheetFailure.style }
            values[key] = try number()
        } while take(",")
        try expect("]")
        return values
    }

    private mutating func sheetCell() throws -> SheetCell {
        try expect("SheetCell(")
        let address = try officeString(limit: 16)
        try expect(",")
        let value: SheetCell.Content
        if take(".formula(") {
            let expression = try officeString(limit: Spreadsheet.formulaLimit)
            var cached: SheetValue?
            if take(",") { try expect("cached:"); cached = try sheetScalar() }
            try expect(")")
            value = .formula(expression, cached: cached)
        } else {
            switch try sheetScalar() {
            case .blank: value = .blank
            case .text(let s): value = .text(s)
            case .boolean(let b): value = .boolean(b)
            case .number(let n): value = .number(n)
            case .error(let s): value = .error(s)
            }
        }
        var cell = SheetCell(address, value)
        try officeFields(["style:", "link:"]) { field, reader in
            if field == "style:" { cell.style = try reader.sheetStyle() }
            else { cell.link = try reader.officeString(limit: 2048) }
        }
        return cell
    }

    private mutating func sheetScalar() throws -> SheetValue {
        if take(".blank") { return .blank }
        let value: SheetValue
        if take(".number(") { value = .number(try number()) }
        else if take(".text(") { value = .text(try officeString()) }
        else if take(".boolean(") { value = .boolean(try officeBool()) }
        else if take(".error(") { value = .error(try officeString()) }
        else { throw MediaFailure.invalidSource }
        try expect(")")
        return value
    }

    private mutating func sheetStyle() throws -> SheetStyle {
        try expect("SheetStyle(")
        var style = SheetStyle()
        try officeFields(["bold:", "italic:", "fontSize:", "color:", "fill:", "alignment:", "format:"],
                         first: true) { field, r in
            switch field {
            case "bold:": style.bold = try r.officeBool()
            case "italic:": style.italic = try r.officeBool()
            case "fontSize:": style.fontSize = try r.number()
            case "color:": style.color = try r.officeColor()
            case "fill:": style.fill = try r.officeColor()
            case "alignment:": style.alignment = try r.officeEnum()
            case "format:": style.format = try r.officeEnum()
            default: throw MediaFailure.invalidSource
            }
        }
        return style
    }
}
