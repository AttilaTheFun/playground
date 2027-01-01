import Foundation

public extension Spreadsheet {
    /// Describe changes to the Excel copy before saving it. The source workbook
    /// retains every expression, including ones Excel cannot safely recalculate.
    var excelExportWarning: String? {
        let formulas = ExcelFormulas(self)
        var saved = 0, text = 0
        var locations = [String]()
        for sheet in sheets {
            for cell in sheet.cells {
                guard case let .formula(source, cached) = cell.content,
                      formulas.replacement(source, cached: cached) != nil else { continue }
                if cached == nil || cached == .blank { text += 1 }
                else { saved += 1 }
                if locations.count < 3 { locations.append(sheet.name + "!" + cell.address) }
            }
        }
        let count = saved + text
        guard count > 0 else { return nil }
        let cells = locations.joined(separator: ", ") + (count > locations.count ? ", …" : "")
        if count == 1 {
            let result = saved == 1 ? "its saved value" : "literal text"
            return "The Excel copy replaces 1 formula (\(cells)) with \(result). The original stays in Shaker."
        }
        var changes = [String]()
        if saved > 0 { changes.append(saved == 1 ? "a saved value for 1" : "saved values for \(saved)") }
        if text > 0 { changes.append("literal text for \(text)") }
        return "The Excel copy changes \(count) formulas (\(cells)). It uses "
            + changes.joined(separator: " and ") + ". The originals stay in Shaker."
    }
}

/// A successful local calculation does not prove an expression is portable.
/// Excel can evaluate a different branch after a later edit, so check the
/// entire parsed expression against just the parts we write to the file.
struct ExcelFormulas {
    private let sheets: Set<String>

    init(_ book: Spreadsheet) {
        sheets = Set(book.sheets.map { $0.name.lowercased() })
    }

    /// Nil keeps a live formula. A string replacement is always written as an
    /// inline string, even when a saved result also starts with "=".
    func replacement(_ source: String, cached: SheetValue?) -> SheetValue? {
        if source.utf8.count <= Spreadsheet.formulaLimit,
           let parsed = try? SheetFormula(source, excel: true), parsed.nodes.allSatisfy(allowed) {
            return nil
        }
        if let cached, cached != .blank { return cached }
        return .text(source)
    }

    private func includes(_ sheet: String?) -> Bool {
        guard let sheet else { return true }
        let endpoints = sheet.lowercased().split(separator: ":", omittingEmptySubsequences: false)
        return endpoints.count <= 2 && endpoints.allSatisfy { sheets.contains(String($0)) }
    }

    private func allowed(_ node: SheetFormula.Node) -> Bool {
        switch node {
        case .literal(.error): return false
        case .literal(.text(let value)): return value.utf16.count <= 255
        case .literal, .unary, .binary: return true
        case .cell(let reference): return includes(reference.sheet)
        case .range(let first, let last):
            return first.sheet?.lowercased() == last.sheet?.lowercased() && includes(first.sheet)
        case let .call(name, arguments):
            return Self.builtin(name, count: arguments.count)
        }
    }

    // Only known, self-contained Excel functions. An arbitrary identifier
    // could depend on an omitted named function, an add-in or external data.
    private static func builtin(_ name: String, count: Int) -> Bool {
        switch name {
        case "TRUE", "FALSE", "PI", "NA", "TODAY", "NOW": return count == 0
        case "ABS", "INT", "SQRT", "SIGN", "EXP", "LN", "LOG10", "SIN", "COS", "TAN",
             "NOT", "ISBLANK", "ISERROR", "ISNA", "ISNUMBER", "ISTEXT", "LEN", "TRIM",
             "LOWER", "UPPER", "PROPER", "VALUE", "YEAR", "MONTH", "DAY", "HOUR", "MINUTE",
             "SECOND", "DATEVALUE", "TIMEVALUE", "ROWS", "COLUMNS", "COUNTBLANK":
            return count == 1
        case "ROUND", "ROUNDUP", "ROUNDDOWN", "POWER", "MOD", "IFERROR", "TEXT", "LARGE",
             "SMALL", "COUNTIF", "EXACT", "REPT", "EDATE", "EOMONTH":
            return count == 2
        case "DATE", "TIME", "MID": return count == 3
        case "ROW", "COLUMN": return count <= 1
        case "LOG", "TRUNC", "LEFT", "RIGHT": return (1...2).contains(count)
        case "IF", "SUMIF", "AVERAGEIF", "MATCH", "FIND", "SEARCH": return (2...3).contains(count)
        case "VLOOKUP", "HLOOKUP", "SUBSTITUTE": return (3...4).contains(count)
        case "INDEX": return (2...4).contains(count)
        case "COUNTIFS": return count >= 2 && count.isMultiple(of: 2)
        case "SUMIFS", "AVERAGEIFS": return count >= 3 && !count.isMultiple(of: 2)
        case "SUM", "MIN", "MAX", "AVERAGE", "COUNT", "COUNTA", "PRODUCT", "MEDIAN", "SUMPRODUCT",
             "STDEV", "VAR", "AND", "OR", "CONCATENATE", "SUMSQ":
            return count > 0
        default: return false
        }
    }
}
