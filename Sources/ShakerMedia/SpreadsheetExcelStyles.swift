import Foundation

extension OfficeXML {
    func sheetChild(_ name: String) -> Self? { children.first { $0.name == name } }

    func sheetIndex(_ key: String, default fallback: Int? = nil) throws -> Int {
        if attributes[key] == nil, let fallback { return fallback }
        guard let text = attributes[key], let index = Int(text), index >= 0 else { throw SpreadsheetFileFailure.workbook }
        return index
    }

    func sheetFlag(_ key: String) -> Bool { attributes[key] == "1" || attributes[key] == "true" }
}

struct ExcelStyles {
    struct Entry {
        var style = SheetStyle()
        var omissions = [String]()
    }

    static func fontOmissions(_ font: OfficeXML) -> [String] {
        var losses = [String]()
        if let underline = font.sheetChild("u"), underline.attributes["val"] != "none" {
            losses.append("Underline was omitted.")
        }
        if let strike = font.sheetChild("strike"), strike.attributes["val"] == nil || strike.sheetFlag("val") {
            losses.append("Strikethrough was omitted.")
        }
        // Calibri is the default face declared in Shaker's own XLSX output.
        let face = font.sheetChild("name") ?? font.sheetChild("rFont")
        if let name = face?.attributes["val"], name != "Calibri" {
            losses.append("The custom font was replaced with the default font.")
        }
        return losses
    }

    static let limit = 2048
    private static let formats: [SheetStyle.Format: Int] = [
        .general: 0, .integer: 1, .decimal: 2, .percent: 10, .currency: 164, .date: 165, .time: 166, .dateTime: 167,
    ]

    /// Inspect the first numeric section. Quoted units, spacing directives
    /// and colors like [Red] are not date/time tokens. Return nil for
    /// elapsed time because a clock format would wrap after 24 hours.
    private static func customFormat(_ code: String) -> SheetStyle.Format? {
        var tokens = ""
        var scanner = code.makeIterator()
        while let c = scanner.next(), c != ";" {
            switch c {
            case "\"", "[":
                let end: Character = c == "[" ? "]" : "\""
                var literal = ""
                while let next = scanner.next(), next != end { literal.append(next) }
                if c == "[" {
                    if ["h", "hh", "m", "mm", "s", "ss"].contains(literal) { return nil }
                    if literal.hasPrefix("$$") || literal.hasPrefix("$usd") { tokens.append("$") }
                } else if literal.contains("$") || literal == "usd" { tokens.append("$") }
            case "\\":
                if scanner.next() == "$" { tokens.append("$") }
            case "_", "*": _ = scanner.next()
            default: tokens.append(c)
            }
        }
        let time = tokens.contains("h") || tokens.contains("s")
        if tokens.contains("y") || tokens.contains("d") { return time ? .dateTime : .date }
        if time { return .time }
        if tokens.contains("m") { return .date }
        if tokens.contains("%") { return .percent }
        if tokens.contains("$") { return .currency }
        if tokens.contains("0") { return tokens.contains(".") ? .decimal : .integer }
        return .general
    }

    static func read(_ root: OfficeXML) throws -> [Entry] {
        guard root.name == "styleSheet" else { throw SpreadsheetFileFailure.workbook }
        let fonts = root.sheetChild("fonts")?.children ?? []
        let fills = root.sheetChild("fills")?.children ?? []
        let records = root.sheetChild("cellXfs")?.children ?? []
        guard max(fonts.count, fills.count, records.count) <= limit + 2,
              fonts.allSatisfy({ $0.children.count <= 64 }),
              fills.allSatisfy({ $0.children.count <= 64 && $0.children.allSatisfy { $0.children.count <= 64 } })
        else { throw SpreadsheetFileFailure.size }
        var codes = [Int: SheetStyle.Format]()
        var elapsed: Set<Int> = [46] // Excel's built-in [h]:mm:ss
        var approximated = Set<Int>()
        for entry in root.sheetChild("numFmts")?.children ?? [] {
            let id = try entry.sheetIndex("numFmtId")
            guard let code = entry.attributes["formatCode"], code.utf8.count < 4096 else { throw SpreadsheetFileFailure.workbook }
            let lower = code.lowercased()
            guard let format = customFormat(lower) else {
                elapsed.insert(id)
                continue
            }
            codes[id] = format
            if !["\"$\"#,##0.00", "yyyy-mm-dd", "hh:mm:ss", "yyyy-mm-dd hh:mm:ss"].contains(lower) {
                approximated.insert(id)
            }
        }
        // Defer notices until a cell actually uses the style.
        var omissions = [String]()
        func format(_ id: Int) -> SheetStyle.Format {
            if elapsed.contains(id) {
                omissions.append("Elapsed times are kept as numeric day counts.")
                return .general
            }
            if let value = codes[id] {
                if approximated.contains(id) { omissions.append("Custom number formats are approximated. The original numbers are kept.") }
                return value
            }
            switch id {
            case 0, 49: return .general
            case 1, 3, 37, 38: return .integer
            case 2, 4, 39, 40: return .decimal
            case 41, 43:
                omissions.append("Accounting number format \(id) is approximated.")
                return id == 41 ? .integer : .decimal
            case 5...8, 42, 44: return .currency
            case 9, 10: return .percent
            case 14...17: return .date
            case 18...21, 45, 47: return .time
            case 22: return .dateTime
            default:
                omissions.append("Number format \(id) uses the general display.")
                return .general
            }
        }
        func color(_ node: OfficeXML?) -> UInt32? {
            guard let node else { return nil }
            if let value = node.attributes["rgb"], [6, 8].contains(value.utf8.count),
               let parsed = UInt32(value, radix: 16) { return parsed & 0xffffff }
            if node.attributes["theme"] != "1" { omissions.append("Theme or indexed colors use defaults.") }
            return nil
        }
        if records.isEmpty { return [Entry()] }
        return try records.map { record in
            omissions = []
            guard record.name == "xf" else { throw SpreadsheetFileFailure.workbook }
            var style = SheetStyle()
            let font = try record.sheetIndex("fontId", default: 0)
            let fill = try record.sheetIndex("fillId", default: 0)
            if fonts.indices.contains(font) {
                let item = fonts[font]
                if let size = item.sheetChild("sz")?.attributes["val"] {
                    guard let number = SheetCell.Content.decimal(size) else { throw SpreadsheetFailure.style }
                    style.fontSize = number
                }
                func enabled(_ key: String) -> Bool {
                    guard let node = item.sheetChild(key) else { return false }
                    return node.attributes["val"] == nil || node.sheetFlag("val")
                }
                style.bold = enabled("b")
                style.italic = enabled("i")
                omissions += fontOmissions(item)
                style.color = color(item.sheetChild("color")) ?? 0
            } else if font != 0 { throw SpreadsheetFileFailure.workbook }
            if fills.indices.contains(fill) {
                let item = fills[fill].sheetChild("patternFill")
                if item?.attributes["patternType"] == "solid" { style.fill = color(item?.sheetChild("fgColor")) }
                else if fill > 1 { omissions.append("Pattern and gradient fills are omitted.") }
            } else if fill != 0 { throw SpreadsheetFileFailure.workbook }
            let alignment = record.sheetChild("alignment")
            if let horizontal = alignment?.attributes["horizontal"], horizontal != "general" {
                style.alignment = SheetStyle.Alignment(rawValue: horizontal) ?? .automatic
            }
            style.format = format(try record.sheetIndex("numFmtId", default: 0))
            if record.attributes["borderId"].map({ $0 != "0" }) == true || alignment?.sheetFlag("wrapText") == true {
                omissions.append("Cell borders and text wrapping are omitted.")
            }
            return Entry(style: style, omissions: omissions)
        }
    }

    static func xml(_ styles: [SheetStyle]) -> String {
        func rgb(_ value: UInt32) -> String {
            let hex = String(value, radix: 16, uppercase: true)
            return "FF" + String(repeating: "0", count: 6 - hex.count) + hex
        }
        var fonts = "", fills = "", records = ""
        fills += #"<fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>"#
        var fillID = 2
        for (i, style) in styles.enumerated() {
            fonts += "<font>" + (style.bold ? "<b/>" : "") + (style.italic ? "<i/>" : "")
            fonts += #"<sz val="\#(style.fontSize)"/><color rgb="\#(rgb(style.color))"/><name val="Calibri"/></font>"#
            let fill = style.fill != nil ? fillID : 0
            if let color = style.fill {
                fills += #"<fill><patternFill patternType="solid"><fgColor rgb="\#(rgb(color))"/><bgColor indexed="64"/></patternFill></fill>"#
                fillID += 1
            }
            let format = formats[style.format] ?? 0
            records += #"<xf numFmtId="\#(format)" fontId="\#(i)" fillId="\#(fill)" borderId="0" xfId="0" applyFont="1" applyFill="1" applyNumberFormat="1" applyAlignment="1">"#
            if style.alignment != .automatic { records += #"<alignment horizontal="\#(style.alignment.rawValue)"/>"# }
            records += "</xf>"
        }
        return """
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        <numFmts count="4"><numFmt numFmtId="164" formatCode="&quot;$&quot;#,##0.00"/><numFmt numFmtId="165" formatCode="yyyy-mm-dd"/><numFmt numFmtId="166" formatCode="hh:mm:ss"/><numFmt numFmtId="167" formatCode="yyyy-mm-dd hh:mm:ss"/></numFmts>
        <fonts count="\(styles.count)">\(fonts)</fonts><fills count="\(fillID)">\(fills)</fills>
        <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
        <cellXfs count="\(styles.count)">\(records)</cellXfs>
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        </styleSheet>
        """
    }
}
