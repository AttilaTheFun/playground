import Foundation

public extension Spreadsheet {
    /// Describe changes to the Excel copy before saving it. The source workbook
    /// retains every expression, including ones Excel cannot safely recalculate.
    var excelExportWarning: String? { ExcelFormulas(self).warning }
}

/// A successful local calculation does not prove an expression is portable.
/// Excel can evaluate a different branch after a later edit, so check the
/// entire parsed expression against just the parts we write to the file.
struct ExcelFormulas {
    private let sheets: Set<String>
    private(set) var replacements = [[String: SheetValue]]()
    private(set) var warning: String?

    init(_ book: Spreadsheet, snapshot: Spreadsheet.Calculation? = nil) {
        sheets = Set(book.sheets.map { $0.name.lowercased() })
        // Only calculate for the notice if a replacement is needed. The
        // writer always supplies its own snapshot, including any limits.
        lazy var grid = snapshot ?? (try? book.calculated())
        var calculated = 0, saved = 0, text = 0
        var locations = [String]()
        for (i, sheet) in book.sheets.enumerated() {
            var values = [String: SheetValue]()
            for cell in sheet.cells {
                guard case let .formula(source, cached) = cell.content else { continue }
                let parsed = source.utf8.count <= Spreadsheet.formulaLimit ? try? SheetFormula(source, excel: true) : nil
                if let parsed, parsed.nodes.allSatisfy(allowed) { continue }
                // IF may skip the unsupported branch. Its current typed
                // result remains usable even after import discards a cache.
                // Do not reinterpret an unrecognized token such as ſum.
                if parsed != nil, let grid, grid.warning(sheet: i, address: cell.address) == nil {
                    values[cell.address] = grid.value(sheet: i, address: cell.address)
                    calculated += 1
                } else if let cached, cached != .blank {
                    values[cell.address] = cached
                    saved += 1
                } else {
                    values[cell.address] = .text(source)
                    text += 1
                }
                if locations.count < 3 { locations.append(sheet.name + "!" + cell.address) }
            }
            replacements.append(values)
        }
        let count = calculated + saved + text
        guard count > 0 else { return }
        let cells = locations.joined(separator: ", ") + (count > locations.count ? ", …" : "")
        if count == 1 {
            let result = calculated == 1 ? "its calculated value" : saved == 1 ? "its saved value" : "literal text"
            warning = "The Excel copy replaces 1 formula (\(cells)) with \(result). The original stays in Shaker."
            return
        }
        var changes = [String]()
        if calculated > 0 { changes.append(calculated == 1 ? "a calculated value for 1" : "calculated values for \(calculated)") }
        if saved > 0 { changes.append(saved == 1 ? "a saved value for 1" : "saved values for \(saved)") }
        if text > 0 { changes.append("literal text for \(text)") }
        let last = changes.removeLast()
        let list = changes.isEmpty ? last : changes.joined(separator: ", ") + " and " + last
        warning = "The Excel copy changes \(count) formulas (\(cells)). It uses \(list). The originals stay in Shaker."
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
