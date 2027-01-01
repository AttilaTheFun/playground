import Foundation

extension SheetFormula {
    /// Parse a single A1 address using the same sheet quoting and address
    /// limits as the spreadsheet. Never evaluate a hyperlink as a formula.
    static func linkTarget(_ location: String) -> Reference? {
        guard location.utf8.count <= 160, let parsed = try? SheetFormula("=" + location),
              case .cell(let reference) = parsed.nodes[parsed.root],
              reference.full == 1..<(1 + location.utf8.count) else { return nil }
        return reference
    }
}

extension Spreadsheet {
    /// Update direct sheet qualifiers, including those inside formulas we
    /// cannot calculate. Quoted string literals and other books stay intact.
    public func renaming(sheet: Int, to name: String) throws -> Self {
        guard sheets.indices.contains(sheet) else { throw SpreadsheetFailure.selection }
        let old = sheets[sheet].name.lowercased()
        var result = self
        result.sheets[sheet].name = name
        guard name.utf16.count <= 31 else { throw SpreadsheetFailure.sheetName }
        let replacement = "'" + name.replacingOccurrences(of: "'", with: "''") + "'"
        for s in sheets.indices {
            for (i, cell) in sheets[s].cells.enumerated() {
                if case .cell(let location) = cell.destination, let ref = SheetFormula.linkTarget(location),
                   ref.sheet?.lowercased() == old, let split = location.lastIndex(of: "!") {
                    result.sheets[s].cells[i].link = "#cell:" + replacement + location[split...]
                }
                guard case let .formula(source, cached) = cell.content else { continue }
                var scanner = FormulaText(source)
                var output = [UInt8]()
                while scanner.next != 0 {
                    let start = scanner.index
                    let token: String
                    if scanner.next == 34 || scanner.next == 39 {
                        let quote = scanner.next
                        guard let string = scanner.quoted(quote) else { throw SpreadsheetFailure.formula }
                        token = quote == 39 ? string : ""
                    } else if FormulaText.word(scanner.next) {
                        token = scanner.identifier()
                    } else {
                        output.append(scanner.next)
                        scanner.index += 1
                        continue
                    }
                    let end = scanner.index
                    scanner.space()
                    let prefix = scanner.bytes[..<start].last { !FormulaText.space($0) }
                    // Jan!A1:Jan!B2 has two ordinary sheet qualifiers.
                    // Jan:Mar!A1 has one qualifier spanning several sheets.
                    if !token.isEmpty, prefix != 33, prefix != 36,
                       let (first, last) = scanner.sheetRange(startingWith: token) {
                        if prefix != 93, !first.contains("["), first.lowercased() == old || last.lowercased() == old {
                            throw SpreadsheetFailure.referenceEdit
                        }
                        output += scanner.bytes[start..<scanner.index]
                        continue
                    }
                    if scanner.next == 33, token.lowercased() == old, prefix != 93 {
                        output += replacement.utf8
                    } else { output += scanner.bytes[start..<end] }
                    output += scanner.bytes[end..<scanner.index]
                    guard output.count <= Self.formulaLimit else { throw SpreadsheetFailure.formula }
                }
                result.sheets[s].cells[i].content = .formula(String(decoding: output, as: UTF8.self), cached: cached)
            }
        }
        try result.validate()
        return result
    }
}

/// Byte indexes are only used for ASCII delimiters. Unicode labels and
/// doubled quotation marks are retained when editing a sheet name.
struct FormulaText {
    let bytes: [UInt8]
    var index = 0

    init(_ text: String) { bytes = Array(text.utf8) }
    var next: UInt8 { index < bytes.count ? bytes[index] : 0 }
    static func space(_ byte: UInt8) -> Bool {
        byte == 32 || byte == 9 || byte == 10 || byte == 13
    }
    mutating func space() {
        while Self.space(next) { index += 1 }
    }

    static func letter(_ c: UInt8) -> Bool { (65...90).contains(c & 0xdf) }
    static func digit(_ c: UInt8) -> Bool { (48...57).contains(c) }
    static func word(_ c: UInt8) -> Bool {
        letter(c) || digit(c) || c == 95 || c == 46 || c >= 128
    }

    mutating func identifier() -> String {
        let start = index
        while Self.word(next) { index += 1 }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    // Accept a single quoted span ('Jan:Mar'!) or separate endpoint
    // tokens. Consume both names together so an external range is untouched.
    mutating func sheetRange(startingWith first: String) -> (String, String)? {
        if next == 33, let colon = first.firstIndex(of: ":") {
            return (String(first[..<colon]), String(first[first.index(after: colon)...]))
        }
        guard next == 58 else { return nil }
        var trial = self
        trial.index += 1
        trial.space()
        let last: String
        if trial.next == 39, let name = trial.quoted(39) { last = name }
        else if Self.word(trial.next) { last = trial.identifier() }
        else { return nil }
        trial.space()
        guard trial.next == 33 else { return nil }
        index = trial.index
        return (first, last)
    }

    mutating func quoted(_ quote: UInt8) -> String? {
        index += 1
        var value = [UInt8]()
        while next != 0 {
            if next == quote {
                index += 1
                if next != quote { return String(decoding: value, as: UTF8.self) }
            }
            value.append(next)
            index += 1
        }
        return nil
    }
}
