import Foundation

/// Sheets are ordered. Only authored cells and explicit sizes are stored.
/// Sheet indexes are zero-based. Rows and columns use one-based A1 coordinates.
public struct Spreadsheet: Equatable, Sendable {
    public var sheets: [Worksheet]
    /// Durable import notices are independent of current calculation warnings.
    public var warnings: [String]
    /// Keep the workbook's original epoch. Formulas always see unmodified serial numbers.
    public var date1904: Bool

    public init(sheets: [Worksheet] = [Worksheet(name: "Sheet1")], warnings: [String] = [], date1904: Bool = false) {
        self.sheets = sheets
        self.warnings = warnings
        self.date1904 = date1904
    }
}

public struct Worksheet: Equatable, Sendable {
    public var name: String
    public var cells: [SheetCell]
    /// One-based indexes and sizes in points.
    public var columnWidths: [Int: Double]
    public var rowHeights: [Int: Double]
    /// Non-overlapping rectangles such as A1:C1. Only the top left stores a value.
    public var mergedCells: [String]
    public var frozenRows: Int
    public var frozenColumns: Int

    public init(name: String, cells: [SheetCell] = [], columnWidths: [Int: Double] = [:],
                rowHeights: [Int: Double] = [:], mergedCells: [String] = [],
                frozenRows: Int = 0, frozenColumns: Int = 0) {
        self.name = name
        self.cells = cells
        self.columnWidths = columnWidths
        self.rowHeights = rowHeights
        self.mergedCells = mergedCells
        self.frozenRows = frozenRows
        self.frozenColumns = frozenColumns
    }

    public func cell(at address: String) -> SheetCell? {
        guard let key = SheetAddress(address)?.name else { return nil }
        return cells.first { $0.address == key }
    }
}

public struct SheetAddress: Hashable, Sendable {
    public let row: Int
    public let column: Int

    public init(row: Int, column: Int) {
        self.row = row
        self.column = column
    }

    public init?(_ address: String) {
        guard (2...8).contains(address.utf8.count) else { return nil }
        var row = 0, column = 0
        for byte in address.utf8 {
            if (65...90).contains(byte & 0xdf), row == 0 {
                column = column * 26 + Int(byte & 0xdf) - 64
                guard column <= Spreadsheet.columnLimit else { return nil }
            } else if (48...57).contains(byte), column > 0 {
                row = row * 10 + Int(byte - 48)
                guard row > 0, row <= Spreadsheet.rowLimit else { return nil }
            } else { return nil }
        }
        guard row > 0 else { return nil }
        self.init(row: row, column: column)
    }

    public static func columnName(_ column: Int) -> String {
        guard (1...Spreadsheet.columnLimit).contains(column) else { return "" }
        var letters = [UInt8](), n = column
        while n > 0 {
            n -= 1
            letters.append(UInt8(n % 26 + 65))
            n /= 26
        }
        return String(decoding: letters.reversed(), as: UTF8.self)
    }

    /// Out-of-bounds coordinates have no name. A workbook containing one fails validation.
    public var name: String {
        guard (1...Spreadsheet.rowLimit).contains(row), (1...Spreadsheet.columnLimit).contains(column)
        else { return "" }
        return Self.columnName(column) + String(row)
    }
}

/// The result of a calculation, or the value cached by a spreadsheet author.
public enum SheetValue: Equatable, Sendable {
    case blank, text(String), number(Double), boolean(Bool), error(String)

    public var display: String {
        switch self {
        case .blank: return ""
        case .text(let text), .error(let text): return text
        case .boolean(let flag): return flag ? "TRUE" : "FALSE"
        case .number(let number):
            guard number.isFinite else { return "#NUM!" }
            if number == 0 { return "0" }
            let string = String(number)
            return string.hasSuffix(".0") ? String(string.dropLast(2)) : string
        }
    }
}

public struct SheetCell: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        case blank, text(String), number(Double), boolean(Bool), error(String)
        /// The original expression, including "=". A cache is a historical
        /// result, never a replacement for a supported calculation.
        case formula(String, cached: SheetValue? = nil)

        /// Only direct editor entry interprets a leading "=". A single
        /// leading apostrophe quotes the remainder, including whitespace.
        public static func parse(_ input: String) -> Self {
            if input.isEmpty { return .blank }
            if input.hasPrefix("'") { return .text(String(input.dropFirst())) }
            if input.hasPrefix("=") { return .formula(input) }
            if input.uppercased() == "TRUE" { return .boolean(true) }
            if input.uppercased() == "FALSE" { return .boolean(false) }
            if let value = decimal(input) { return .number(value) }
            return .text(input)
        }

        static func decimal(_ input: String) -> Double? {
            guard !input.isEmpty, input.utf8.allSatisfy({ (48...57).contains($0) || [43, 45, 46, 69, 101].contains($0) }),
                  let number = Double(input), number.isFinite else { return nil }
            return number
        }

        var literal: SheetValue? {
            switch self {
            case .blank: .blank
            case .text(let value): .text(value)
            case .number(let value): .number(value)
            case .boolean(let value): .boolean(value)
            case .error(let value): .error(value)
            case .formula: nil
            }
        }
    }

    public let address: String
    public var content: Content
    public var style: SheetStyle
    /// A passive web or email address, or a local #cell:Sheet!A1 destination.
    public var link: String?
    public var destination: OfficeLink? { link.flatMap(OfficeLink.init) }

    public init(_ address: String, _ content: Content, style: SheetStyle = SheetStyle(), link: String? = nil) {
        self.address = SheetAddress(address)?.name ?? address
        self.content = content
        self.style = style
        self.link = link
    }

    /// The editable expression, with quotes restored where needed to keep
    /// literal text literal on the next entry.
    public var input: String {
        switch content {
        case .formula(let expression, _): return expression
        case .text(let text): return Content.parse(text) == content ? text : "'" + text
        default: return content.literal?.display ?? ""
        }
    }
}

public enum SpreadsheetFailure: LocalizedError, Equatable {
    case sheetCount, sheetName, selection, address, duplicate, cellCount, text, number, style
    case formula, calculationLimit, tooLarge, source
    case merge, referenceEdit, link
    case formulaEdit(String)

    public var errorDescription: String? {
        switch self {
        case .sheetCount: "Keep between 1 and 16 sheets."
        case .sheetName: "Give each sheet a different name of up to 31 characters, without brackets, slashes, colons, question marks or asterisks."
        case .selection: "Select an existing sheet."
        case .address: "Use a cell address from A1 to IV10000."
        case .duplicate: "A cell address appears more than once on a sheet."
        case .cellCount: "Keep up to 20,000 cells across all sheets."
        case .text: "Check text lengths and remove unsupported control characters."
        case .number: "Use finite numbers."
        case .style: "Check cell colors, font size and row or column sizes."
        case .formula: "Start formulas with = and keep each at or below 4 KiB."
        case .calculationLimit: "This calculation is too large. Shorten the ranges or simplify the formulas."
        case .tooLarge: "This workbook is too large to save as Swift."
        case .source: "Open a Spreadsheet expression containing literal sheets and cells."
        case .merge: "Merge a rectangle without overlaps. Keep values only in the upper left cell."
        case .link: "Use a web link, a mailto address or an existing sheet and cell such as #cell:Sheet1!A1."
        case .formulaEdit(let location):
            "Shaker can’t safely update the formula in \(location). Change it before moving these cells."
        case .referenceEdit:
            "Check formula references before moving rows or columns. Sheets at either end of a formula’s sheet range can’t be renamed."
        }
    }
}

public extension Spreadsheet {
    static let sheetLimit = 16
    static let rowLimit = 10_000
    static let columnLimit = 256
    static let cellLimit = 20_000
    static let textLimit = 2 * 1024 * 1024
    static let formulaLimit = 4096
    static let sourceLimit = 8 * 1024 * 1024

    func validate() throws {
        guard (1...Self.sheetLimit).contains(sheets.count) else { throw SpreadsheetFailure.sheetCount }
        guard warnings.count <= 128 else { throw SpreadsheetFailure.text }
        var names = Set<String>(), linkedSheets = Set<String>()
        var cells = Self.cellLimit, text = Self.textLimit, sizes = Self.cellLimit
        func check(_ string: String, maxBytes: Int = 32_767) throws {
            guard string.utf8.count <= min(text, maxBytes), string.unicodeScalars.allSatisfy({
                [9, 10, 13].contains($0.value) || ($0.value >= 32 && $0.value != 0xfffe && $0.value != 0xffff)
            }) else { throw SpreadsheetFailure.text }
            text -= string.utf8.count
        }
        func scalar(_ value: SheetValue?) throws {
            switch value {
            case .text(let string): try check(string)
            case .error(let string): try check(string, maxBytes: 128)
            case .number(let number) where !number.isFinite: throw SpreadsheetFailure.number
            default: break
            }
        }
        for warning in warnings { try check(warning, maxBytes: 1024) }
        for sheet in sheets {
            guard (1...31).contains(sheet.name.utf16.count),
                  !sheet.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !sheet.name.hasPrefix("'"), !sheet.name.hasSuffix("'"),
                  !sheet.name.unicodeScalars.contains(where: { $0.value < 32 || "[]:*?/\\".unicodeScalars.contains($0) }),
                  names.insert(sheet.name.lowercased()).inserted else { throw SpreadsheetFailure.sheetName }
            try check(sheet.name)
            guard sheet.cells.count <= cells else { throw SpreadsheetFailure.cellCount }
            cells -= sheet.cells.count
            guard sheet.columnWidths.count <= sizes, sheet.rowHeights.count <= sizes - sheet.columnWidths.count,
                  sheet.columnWidths.allSatisfy({ (1...Self.columnLimit).contains($0.key) && (1...1024).contains($0.value) }),
                  sheet.rowHeights.allSatisfy({ (1...Self.rowLimit).contains($0.key) && (1...409).contains($0.value) })
            else { throw SpreadsheetFailure.style }
            sizes -= sheet.columnWidths.count + sheet.rowHeights.count
            guard (0..<Self.rowLimit).contains(sheet.frozenRows),
                  (0..<Self.columnLimit).contains(sheet.frozenColumns) else { throw SpreadsheetFailure.style }
            let merges = try sheet.checkedMerges()
            var seen = Set<String>()
            for cell in sheet.cells {
                guard let position = SheetAddress(cell.address) else { throw SpreadsheetFailure.address }
                if let link = cell.link {
                    try check(link, maxBytes: 2048)
                    switch cell.destination {
                    case .web, .email: break
                    case .cell(let location):
                        guard let ref = SheetFormula.linkTarget(location) else { throw SpreadsheetFailure.link }
                        if let name = ref.sheet { linkedSheets.insert(name.lowercased()) }
                    default: throw SpreadsheetFailure.link
                    }
                }
                if cell.content != .blank || cell.link != nil, merges.contains(where: { $0.start != position && $0.contains(position) }) {
                    throw SpreadsheetFailure.merge
                }
                guard seen.insert(cell.address).inserted else { throw SpreadsheetFailure.duplicate }
                guard cell.style.color <= 0xffffff, (cell.style.fill ?? 0) <= 0xffffff,
                      (1...409).contains(cell.style.fontSize) else { throw SpreadsheetFailure.style }
                if case let .formula(expression, cached) = cell.content {
                    guard expression.hasPrefix("="), expression.utf8.count <= Self.formulaLimit
                    else { throw SpreadsheetFailure.formula }
                    try check(expression)
                    try scalar(cached)
                } else {
                    try scalar(cell.content.literal)
                }
            }
        }
        guard linkedSheets.isSubset(of: names) else { throw SpreadsheetFailure.link }
    }

    /// An unstyled, unlinked blank needs no sparse storage.
    func setting(_ cell: SheetCell, in sheet: Int) throws -> Self {
        guard sheets.indices.contains(sheet) else { throw SpreadsheetFailure.selection }
        guard SheetAddress(cell.address) != nil else { throw SpreadsheetFailure.address }
        var result = self
        let empty = cell.content == .blank && cell.style == SheetStyle() && cell.link == nil
        if let i = sheets[sheet].cells.firstIndex(where: { $0.address == cell.address }) {
            if empty { result.sheets[sheet].cells.remove(at: i) }
            else { result.sheets[sheet].cells[i] = cell }
        } else if !empty { result.sheets[sheet].cells.append(cell) }
        try result.validate()
        return result
    }

    func addingSheet(named name: String) throws -> Self {
        var result = self
        result.sheets.append(Worksheet(name: name))
        try result.validate()
        return result
    }
}
