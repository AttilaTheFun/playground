import Foundation

public enum SpreadsheetFileFailure: LocalizedError, Equatable {
    case delimited, size, workbook, unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .delimited: "Choose UTF-8 CSV or TSV with matching quotes and a comma or tab separator."
        case .size: "The spreadsheet exceeds the supported file size or layout limits."
        case .workbook: "Check that the file is an intact Excel workbook."
        case .unsupported(let reason): reason
        }
    }
}

public extension SheetCell.Content {
    /// Explicit conversion for imported labels. Keep identifiers and inputs
    /// outside decimal precision as written. Never interpret a formula.
    var convertibleNumber: Double? {
        guard case .text(let text) = self else { return nil }
        let input = text.trimmingCharacters(in: .whitespaces)
        guard let value = Self.decimal(input) else { return nil }
        let unsigned = input.utf8.dropFirst(input.hasPrefix("-") || input.hasPrefix("+") ? 1 : 0)
        let digits: ClosedRange<UInt8> = 48...57
        if unsigned.first == 48, let second = unsigned.dropFirst().first, digits.contains(second) { return nil }
        guard unsigned.lazy.filter({ digits.contains($0) }).count <= 15 else { return nil }
        if value == 0, unsigned.prefix(while: { $0 != 69 && $0 != 101 }).contains(where: { (49...57).contains($0) }) {
            return nil
        }
        return value
    }
}

public extension Spreadsheet {
    /// All nonempty input is literal, including number-like IDs, dates and
    /// formulas. A quoted empty string is distinct from an absent value.
    static func importingDelimited(_ data: Data, delimiter: Character = ",",
                                   name: String = "Sheet1") throws -> Self {
        var cells = [SheetCell]()
        try Delimited.read(data, delimiter: delimiter) { row, column, value in
            guard let value else { return }
            guard cells.count < cellLimit else { throw SpreadsheetFailure.cellCount }
            cells.append(SheetCell(SheetAddress(row: row, column: column).name, .text(value)))
        }
        let book = Self(sheets: [Worksheet(name: name, cells: cells)])
        try book.validate()
        return book
    }

    /// Paste one bounded TSV rectangle in a single change. Empty unquoted
    /// fields clear the old value. Existing cell formatting is retained.
    func pasting(_ tsv: String, at address: String, in sheet: Int, literal: Bool = true,
                 matching copy: CopiedCells? = nil) throws -> Self {
        guard sheets.indices.contains(sheet) else { throw SpreadsheetFailure.selection }
        guard let start = SheetAddress(address) else { throw SpreadsheetFailure.address }
        guard tsv.utf8.count <= Self.sourceLimit else { throw SpreadsheetFileFailure.size }
        try validate()
        var cells = sheets[sheet].cells
        var positions = [String: Int]()
        for (i, cell) in cells.enumerated() { positions[cell.address] = i }
        var edits = 0
        var cleared = Set<Int>()
        func put(_ row: Int, _ column: Int, _ content: SheetCell.Content, _ format: SheetStyle.Format? = nil) throws {
            edits += 1
            guard edits <= Self.cellLimit else { throw SpreadsheetFailure.cellCount }
            let key = SheetAddress(row: start.row + row - 1, column: start.column + column - 1).name
            guard !key.isEmpty else { throw SpreadsheetFailure.address }
            if let i = positions[key] {
                cells[i].content = content
                if let format, cells[i].style.format == .general { cells[i].style.format = format }
                if content == .blank && cells[i].style == SheetStyle() && cells[i].link == nil { cleared.insert(i) }
            } else if content != .blank {
                cells.append(SheetCell(key, content, style: SheetStyle(format: format ?? .general)))
            }
        }
        if let copy, copy.matches(tsv), copy.date1904 == date1904 {
            for (offset, field) in copy.fields.enumerated() {
                try put(1 + offset / copy.width, 1 + offset % copy.width, field.content, field.format)
            }
        } else {
            try Delimited.read(Data(tsv.utf8), delimiter: "\t", removeBOM: false) { row, column, value in
                try put(row, column, value.map { literal ? .text($0) : .parse($0) } ?? .blank)
            }
        }
        var result = self
        result.sheets[sheet].cells = cells.enumerated().compactMap { cleared.contains($0.offset) ? nil : $0.element }
        try result.validate()
        return result
    }

    /// True if protected export would prefix at least one field, including
    /// text returned from a formula. Fail closed when calculation fails.
    func needsTextProtection(sheet: Int) -> Bool {
        guard sheets.indices.contains(sheet), let snapshot = try? calculated() else { return true }
        return sheets[sheet].cells.contains {
            Delimited.protect(snapshot.value(sheet: sheet, address: $0.address))
        }
    }

    /// One sheet of evaluated values. By default prefix potentially active
    /// text with an apostrophe. Use false only for trusted, exact-text exports.
    /// Both modes write a rectangle through the last stored row and column,
    /// with CRLF line endings. Import skips unquoted empty fields, so trailing
    /// rows or columns made entirely of those fields are omitted on export.
    func delimited(sheet: Int, delimiter: Character = ",", protectText: Bool = true) throws -> Data {
        guard sheets.indices.contains(sheet) else { throw SpreadsheetFailure.selection }
        let separator = try Delimited.separator(delimiter)
        let snapshot = try calculated()
        let cells = sheets[sheet].cells.compactMap { cell in SheetAddress(cell.address) }
            .sorted { ($0.row, $0.column) < ($1.row, $1.column) }
        let width = cells.map(\.column).max() ?? 0
        var bytes = [UInt8]()
        var index = 0
        for row in 0..<(cells.last?.row ?? 0) {
            var column = 1
            while index < cells.count && cells[index].row == row + 1 {
                let point = cells[index]
                bytes += repeatElement(separator, count: point.column - column)
                column = point.column
                let value = snapshot.exportValue(sheet: sheet, address: point.name)
                try Delimited.append(value, to: &bytes, separator: separator, protectText: protectText)
                index += 1
            }
            bytes += repeatElement(separator, count: width - column)
            bytes += [13, 10]
        }
        guard bytes.count <= Self.sourceLimit else { throw SpreadsheetFileFailure.size }
        return Data(bytes)
    }
}

enum Delimited {
    static let bom: [UInt8] = [239, 187, 191]

    static func append(_ value: SheetValue, to bytes: inout [UInt8],
                       separator: UInt8, protectText: Bool) throws {
        let string = value.display
        let quote = string.utf8.contains { $0 == separator || $0 == 34 || $0 == 13 || $0 == 10 }
            || value == .text("") || (bytes.isEmpty && string.utf8.starts(with: bom))
        if quote { bytes.append(34) }
        if protectText && protect(value) { bytes.append(39) }
        for byte in string.utf8 {
            if byte == 34 { bytes.append(34) }
            bytes.append(byte)
        }
        if quote { bytes.append(34) }
        guard bytes.count <= Spreadsheet.sourceLimit else { throw SpreadsheetFileFailure.size }
    }

    static func separator(_ character: Character) throws -> UInt8 {
        switch character {
        case ",": return 44
        case "\t": return 9
        default: throw SpreadsheetFileFailure.delimited
        }
    }

    static func protect(_ value: SheetValue) -> Bool {
        let text: String
        switch value {
        case .text(let s), .error(let s): text = s
        default: return false
        }
        for scalar in text.unicodeScalars {
            if [9, 10, 13].contains(scalar.value) { return true }
            if scalar.properties.isWhitespace || scalar.properties.generalCategory == .format { continue }
            return "=+-@＝＋－＠".unicodeScalars.contains(scalar)
        }
        return false
    }

    static func read(_ data: Data, delimiter: Character, removeBOM: Bool = true,
                     field: (Int, Int, String?) throws -> Void) throws {
        let sep = try separator(delimiter)
        guard data.count <= Spreadsheet.sourceLimit else { throw SpreadsheetFileFailure.size }
        let bytes = Array(data)
        var i = removeBOM && bytes.starts(with: bom) ? bom.count : 0
        var row = 1, column = 1, remaining = Spreadsheet.textLimit
        while i < bytes.count || column > 1 {
            guard row <= Spreadsheet.rowLimit, column <= Spreadsheet.columnLimit else { throw SpreadsheetFailure.address }
            let quoted = i < bytes.count && bytes[i] == 34
            var text = [UInt8]()
            if quoted { i += 1 }
            while true {
                if quoted {
                    guard i < bytes.count else { throw SpreadsheetFileFailure.delimited }
                    if bytes[i] == 34 {
                        i += 1
                        if i == bytes.count || bytes[i] != 34 { break }
                    }
                } else {
                    if i == bytes.count || bytes[i] == sep || bytes[i] == 10 || bytes[i] == 13 { break }
                    guard bytes[i] != 34 else { throw SpreadsheetFileFailure.delimited }
                }
                guard text.count < min(32_767, remaining) else { throw SpreadsheetFailure.text }
                text.append(bytes[i])
                i += 1
            }
            remaining -= text.count
            if !quoted && text.isEmpty { try field(row, column, nil) }
            else {
                guard let string = String(validating: text, as: UTF8.self) else { throw SpreadsheetFileFailure.delimited }
                try field(row, column, string)
            }
            guard i < bytes.count else { break }
            let end = bytes[i]
            i += 1
            if end == sep { column += 1 }
            else if end == 13 || end == 10 {
                if end == 13 && i < bytes.count && bytes[i] == 10 { i += 1 }
                row += 1
                column = 1
            } else { throw SpreadsheetFileFailure.delimited }
        }
    }
}
