import Foundation

public extension Spreadsheet.Calculation {
    /// One-based original row numbers for a view. Filtering searches displayed
    /// text, including formatted dates. Sorting uses typed results and keeps
    /// ties in row order. Blank cells come last in both directions.
    func rowIndices(sheet: Int, rows: ClosedRange<Int>, sortColumn: Int? = nil,
                    descending: Bool = false, filterColumn: Int? = nil,
                    containing: String = "") throws -> [Int] {
        guard (0..<count).contains(sheet) else { throw SpreadsheetFailure.selection }
        guard rows.lowerBound >= 1, rows.upperBound <= Spreadsheet.rowLimit,
              [sortColumn, filterColumn].compactMap({ $0 }).allSatisfy({ (1...Spreadsheet.columnLimit).contains($0) })
        else { throw SpreadsheetFailure.address }
        guard containing.utf8.count <= 1024 else { throw SpreadsheetFailure.text }
        let needle = containing.lowercased()
        var remaining = Spreadsheet.sourceLimit
        var matches = [(row: Int, key: SheetSortKey)]()
        let sort = sortColumn.map(SheetAddress.columnName)
        let filter = filterColumn.map(SheetAddress.columnName)
        for row in rows {
            if let filter, !needle.isEmpty {
                let address = filter + String(row)
                guard let cell = cell(sheet: sheet, address: address) else { continue }
                let text = cell.style.formatted(value(sheet: sheet, address: address), date1904: date1904)
                remaining -= text.utf8.count
                guard remaining >= 0 else { throw SpreadsheetFailure.calculationLimit }
                if !text.lowercased().contains(needle) { continue }
            }
            let raw = sort.map { value(sheet: sheet, address: $0 + String(row)) } ?? .blank
            if case .text(let text) = raw {
                remaining -= text.utf8.count
                guard remaining >= 0 else { throw SpreadsheetFailure.calculationLimit }
            }
            matches.append((row, SheetSortKey(raw)))
        }
        if sort != nil {
            matches.sort { a, b in
                if a.key == .blank || b.key == .blank { return a.key != .blank }
                return descending ? a.key > b.key : a.key < b.key
            }
        }
        return matches.map(\.row)
    }

    /// Copy evaluated values in the exact displayed row order, including
    /// empty fields. The result can be pasted as one bounded edit.
    func tsv(sheet: Int, rows: [Int], columns: ClosedRange<Int>, protectText: Bool = true) throws -> String {
        guard (0..<count).contains(sheet) else { throw SpreadsheetFailure.selection }
        guard columns.lowerBound >= 1, columns.upperBound <= Spreadsheet.columnLimit,
              rows.count <= Spreadsheet.rowLimit, rows.allSatisfy({ (1...Spreadsheet.rowLimit).contains($0) })
        else { throw SpreadsheetFailure.address }
        guard rows.count * columns.count <= Spreadsheet.cellLimit else { throw SpreadsheetFailure.cellCount }
        var bytes = [UInt8]()
        var remaining = Spreadsheet.textLimit
        for row in rows {
            for column in columns {
                if column != columns.lowerBound { bytes.append(9) }
                let key = SheetAddress(row: row, column: column).name
                let raw = value(sheet: sheet, address: key)
                let prefix = protectText && Delimited.protect(raw) ? 1 : 0
                let size = raw.display.utf8.count + prefix
                guard size <= min(32_767, remaining) else { throw SpreadsheetFailure.text }
                remaining -= size
                try Delimited.append(raw, to: &bytes, separator: 9, protectText: protectText)
            }
            bytes += [13, 10]
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// Comparable synthesis orders numbers, text, booleans and errors by case,
/// and then by payload. Blank placement is handled independently.
private enum SheetSortKey: Comparable {
    case number(Double), text(String), boolean(Int), error(String), blank

    init(_ value: SheetValue) {
        switch value {
        case .number(let n): self = .number(n)
        case .text(let text): self = .text(text.lowercased())
        case .boolean(let b): self = .boolean(b ? 1 : 0)
        case .error(let code): self = .error(code)
        case .blank: self = .blank
        }
    }
}
