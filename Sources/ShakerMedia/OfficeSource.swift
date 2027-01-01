import Foundation

func literal(_ number: Double) -> String {
    Int(exactly: number).map { String($0) } ?? String(number)
}

func rgb(_ color: UInt32) -> String {
    let digits = String(color, radix: 16, uppercase: true)
    return "0x" + String(repeating: "0", count: max(0, 6 - digits.count)) + digits
}

func quoted(_ text: String) -> String {
    var source = "\""
    for scalar in text.unicodeScalars {
        switch scalar {
        case "\"": source += "\\\""
        case "\\": source += "\\\\"
        case "\n": source += "\\n"
        case "\r": source += "\\r"
        case "\t": source += "\\t"
        case "\u{2028}", "\u{2029}", "\u{7F}"..."\u{9F}":
            source += "\\u{" + String(scalar.value, radix: 16) + "}"
        default: source.unicodeScalars.append(scalar)
        }
    }
    return source + "\""
}

extension RecipeReader {
    mutating func officeColor() throws -> UInt32 {
        if !take("0x") { return try number() }
        let hex = bytes.prefix { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
        guard hex.count <= 6, let value = UInt32(String(decoding: hex, as: UTF8.self), radix: 16)
        else { throw DeckFailure.color }
        bytes = bytes.dropFirst(hex.count)
        return value
    }

    mutating func officeBool() throws -> Bool {
        if take("true") { return true }
        try expect("false")
        return false
    }

    mutating func officeString(limit: Int = Deck.textLimit) throws -> String {
        try expect("\"")
        var result = [UInt8]()
        while let byte = bytes.popFirst() {
            if byte == 34 {
                guard result.count <= limit, let text = String(bytes: result, encoding: .utf8) else { throw DeckFailure.text }
                return text
            }
            guard result.count < limit, byte >= 32 else { throw DeckFailure.text }
            if byte != 92 { result.append(byte); continue }
            switch bytes.popFirst() {
            case 34: result.append(34)
            case 92: result.append(92)
            case 110: result.append(10)
            case 114: result.append(13)
            case 116: result.append(9)
            case 117:
                guard bytes.popFirst() == 123, let end = bytes.prefix(9).firstIndex(of: 125),
                      let code = UInt32(String(decoding: bytes[..<end], as: UTF8.self), radix: 16),
                      let scalar = Unicode.Scalar(code) else { throw DeckFailure.text }
                bytes = bytes[(end + 1)...]
                result.append(contentsOf: String(scalar).utf8)
            default: throw DeckFailure.source
            }
        }
        throw DeckFailure.source
    }
}

extension TextRun {
    var swiftExpression: String {
        var fields = [quoted(text)]
        if let font { fields.append("font: \(quoted(font))") }
        if let size { fields.append("size: \(literal(size))") }
        if let bold { fields.append("bold: \(bold)") }
        if let italic { fields.append("italic: \(italic)") }
        if let underline { fields.append("underline: \(underline)") }
        if let strike { fields.append("strike: \(strike)") }
        if let color { fields.append("color: \(rgb(color))") }
        if let highlight { fields.append("highlight: \(rgb(highlight))") }
        if let link { fields.append("link: \(quoted(link))") }
        return "TextRun(" + fields.joined(separator: ", ") + ")"
    }
}

func swiftWarnings(_ warnings: [String]) -> String {
    warnings.isEmpty ? "" : ", warnings: [" + warnings.map(quoted).joined(separator: ", ") + "]"
}

extension RecipeReader {
    /// These files are read as data. Refuse labels that a Swift initializer
    /// could not accept, and leave other expressions for the source editor.
    mutating func officeFields(
        _ labels: [String], first: Bool = false, _ read: (String, inout RecipeReader) throws -> Void
    ) throws {
        var remaining = labels[...]
        if first, take(")") { return }
        var atStart = first
        while atStart || take(",") {
            atStart = false
            guard let index = remaining.firstIndex(where: { take($0) }) else { throw MediaFailure.invalidSource }
            remaining = remaining[(index + 1)...]
            try read(labels[index], &self)
        }
        try expect(")")
    }

    mutating func officeArray<T>(limit: Int, _ read: (inout RecipeReader) throws -> T) throws -> [T] {
        try expect("[")
        var values = [T]()
        while !take("]") {
            guard values.count < limit else { throw MediaFailure.limit }
            values.append(try read(&self))
            if !take(",") { try expect("]"); break }
        }
        return values
    }

    mutating func officeEnum<T: RawRepresentable & CaseIterable>() throws -> T where T.RawValue == String {
        try expect(".")
        // A name can start with another name, e.g. dateTime and date.
        let name = bytes.prefix { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
        guard name.count <= 64, let value = T(rawValue: String(decoding: name, as: UTF8.self))
        else { throw MediaFailure.invalidSource }
        bytes = bytes.dropFirst(name.count)
        return value
    }

    mutating func officeRun() throws -> TextRun {
        try expect("TextRun(")
        var run = TextRun(try officeString())
        try officeFields(["font:", "size:", "bold:", "italic:", "underline:", "strike:", "color:", "highlight:", "link:"]) { field, r in
            switch field {
            case "font:": run.font = try r.officeString(limit: 256)
            case "size:": run.size = try r.number()
            case "bold:": run.bold = try r.officeBool()
            case "italic:": run.italic = try r.officeBool()
            case "underline:": run.underline = try r.officeBool()
            case "strike:": run.strike = try r.officeBool()
            case "color:": run.color = try r.officeColor()
            case "highlight:": run.highlight = try r.officeColor()
            case "link:": run.link = try r.officeString(limit: 2048)
            default: throw MediaFailure.invalidSource
            }
        }
        guard run.isValid else { throw MediaFailure.invalidSource }
        return run
    }

    mutating func officeWarnings() throws -> [String] {
        try officeArray(limit: 256) { try $0.officeString() }
    }
}

extension RecipeReader {
    static func officeSource<T>(_ source: String, editor: String, _ read: (inout Self) throws -> T) throws -> T {
        guard source.utf8.count <= 8_388_608 else { throw MediaFailure.limit }
        var reader = RecipeReader(bytes: Array(source.utf8)[...])
        try reader.expect("import ShakerEditor")
        try reader.expect("import ShakerMedia")
        try reader.expect("#Editor(\"\(editor)\")")
        let value = try read(&reader)
        reader.skip()
        guard reader.bytes.isEmpty else { throw MediaFailure.invalidSource }
        return value
    }
}
