import Foundation

/// A small XML tree for UTF-8 Office parts. Keep qualified attribute names
/// (notably r:id) and only the text immediately inside each element.
@_spi(Office) public struct OfficeXML: Sendable {
    public let name: String
    public let attributes: [String: String]
    public let children: [OfficeXML]
    public let text: String

    public static func parse(_ data: Data) throws -> Self {
        try parse(data, worksheet: false)
    }

    static func parse(_ data: Data, worksheet: Bool) throws -> Self {
        guard data.count <= 8 * 1024 * 1024 else { throw Failure.size(data.count) }
        guard let input = String(validating: data, as: UTF8.self),
              input.unicodeScalars.allSatisfy({ allowed($0.value) }) else { throw Failure.invalid }
        // A worksheet can have 20,000 inline strings (seven items each)
        // and 10,000 separately formatted rows. Keep the byte cap unchanged.
        var reader = Reader(bytes: Array(input.utf8), itemLimit: worksheet ? 300_000 : 200_000)
        return try reader.document()
    }

    public static func escape(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            case "\t": result += "&#9;"
            case "\n": result += "&#10;"
            case "\r": result += "&#13;"
            default: result.unicodeScalars.append(allowed(scalar.value) ? scalar : "\u{fffd}")
            }
        }
        return result
    }

    private static func allowed(_ value: UInt32) -> Bool {
        value == 9 || value == 10 || value == 13 || (32...0xd7ff).contains(value)
            || (0xe000...0xfffd).contains(value) || (0x10000...0x10ffff).contains(value)
    }

    private enum Failure: LocalizedError {
        case invalid, size(Int), complexity(Int, Int), depth, attributes, name
        var errorDescription: String? {
            switch self {
            case .invalid: "An Office XML part is malformed or uses unsupported markup."
            case .size(let bytes):
                "An Office XML part is \(officeCount(bytes)) bytes. Keep each part within 8 MiB."
            case .complexity(let bytes, let limit):
                "An Office XML part (\(officeCount(bytes)) bytes) exceeds \(officeCount(limit)) elements and attributes combined. Simplify the content or split it into smaller files."
            case .depth: "An Office XML part is nested more than 64 levels deep."
            case .attributes: "An Office XML element has more than 256 attributes."
            case .name: "An Office XML name is longer than 512 bytes."
            }
        }
    }

    private struct Reader {
        let bytes: [UInt8]
        let itemLimit: Int
        var index = 0
        var items = 0

        mutating func countItem() throws {
            guard items < itemLimit else { throw Failure.complexity(bytes.count, itemLimit) }
            items += 1
        }

        var next: UInt8 { index < bytes.count ? bytes[index] : 0 }

        mutating func take(_ token: String) -> Bool {
            guard next == token.utf8.first, bytes[index...].starts(with: token.utf8) else { return false }
            index += token.utf8.count
            return true
        }

        @discardableResult mutating func space() -> Bool {
            let start = index
            while next == 32 || next == 9 || next == 10 || next == 13 { index += 1 }
            return start != index
        }

        mutating func name() throws -> String {
            func initial(_ b: UInt8) -> Bool {
                b == 95 || (65...90).contains(b) || (97...122).contains(b) || b >= 128
            }
            let start = index
            for part in 0...1 {
                guard initial(next) else { throw Failure.invalid }
                repeat { index += 1 } while initial(next) || (48...57).contains(next) || next == 45 || next == 46
                if part == 1 || !take(":") { break }
            }
            guard index - start <= 512 else { throw Failure.name }
            return String(decoding: bytes[start..<index], as: UTF8.self)
        }

        mutating func entity() throws -> Unicode.Scalar {
            if take("amp;") { return "&" }
            if take("lt;") { return "<" }
            if take("gt;") { return ">" }
            if take("apos;") { return "'" }
            if take("quot;") { return "\"" }
            guard take("#") else { throw Failure.invalid }
            let radix: UInt32 = take("x") ? 16 : 10
            var value: UInt32 = 0
            while next != 59 {
                let digit: UInt8
                switch next {
                case 48...57: digit = next - 48
                case 65...70: digit = next - 55
                case 97...102: digit = next - 87
                default: throw Failure.invalid
                }
                guard digit < radix else { throw Failure.invalid }
                value = value * radix + UInt32(digit)
                guard value <= 0x10ffff else { throw Failure.invalid }
                index += 1
            }
            guard allowed(value), let scalar = Unicode.Scalar(value) else { throw Failure.invalid }
            index += 1
            return scalar
        }

        // Preserve whitespace, apart from XML's line ending and attribute
        // normalization. Character references are decoded exactly once.
        mutating func content(until end: UInt8, cdata: Bool = false) throws -> String {
            var result = ""
            while true {
                let start = index
                while next != 0 && next != end && next != 13 && next != 10 && next != 9
                        && (cdata || (next != 38 && next != 60 && next != 93)) { index += 1 }
                result += String(decoding: bytes[start..<index], as: UTF8.self)
                guard next != 0 else { throw Failure.invalid }
                if next == 93 {
                    if (cdata || end == 60) && take("]]>") {
                        guard cdata else { throw Failure.invalid }
                        return result
                    }
                    result += "]"
                    index += 1
                } else if next == end {
                    return result
                } else if next == 38 {
                    index += 1
                    result.unicodeScalars.append(try entity())
                } else {
                    guard next != 60 else { throw Failure.invalid }
                    let tab = next == 9, cr = next == 13
                    index += 1
                    if cr && next == 10 { index += 1 }
                    result += cdata || end == 60 ? (tab ? "\t" : "\n") : " "
                }
            }
        }

        mutating func attributes() throws -> [String: String] {
            var result = [String: String]()
            while space(), next != 47, next != 62, next != 63 {
                guard result.count < 256 else { throw Failure.attributes }
                try countItem()
                let key = try name()
                space()
                guard result[key] == nil, take("=") else { throw Failure.invalid }
                space()
                let quote = next
                guard quote == 34 || quote == 39 else { throw Failure.invalid }
                index += 1
                result[key] = try content(until: quote)
                index += 1
            }
            return result
        }

        // The only non-element markup accepted is inert. No DTD, entity
        // declarations, external loads or processing instruction execution.
        mutating func skipMarkup() throws -> Bool {
            if take("<!--") {
                while next != 0 {
                    if take("--") {
                        guard take(">") else { throw Failure.invalid }
                        return true
                    }
                    index += 1
                }
                throw Failure.invalid
            }
            if take("<?") {
                guard try name().lowercased() != "xml" else { throw Failure.invalid }
                while next != 0 {
                    if take("?>") { return true }
                    index += 1
                }
                throw Failure.invalid
            }
            return false
        }

        mutating func element(depth: Int) throws -> OfficeXML {
            guard depth <= 64 else { throw Failure.depth }
            try countItem()
            guard take("<") else { throw Failure.invalid }
            let qualified = try name()
            let attributes = try attributes()
            var children = [OfficeXML]()
            var text = ""
            if !take("/>") {
                guard take(">") else { throw Failure.invalid }
                while !take("</") {
                    if next != 60 { text += try content(until: 60) }
                    else if take("<![CDATA[") { text += try content(until: 93, cdata: true) }
                    else if try !skipMarkup() { children.append(try element(depth: depth + 1)) }
                }
                guard try name().utf8.elementsEqual(qualified.utf8) else { throw Failure.invalid }
                space()
                guard take(">") else { throw Failure.invalid }
            }
            let local = qualified.split(separator: ":").last.map(String.init) ?? qualified
            return OfficeXML(name: local, attributes: attributes, children: children, text: text)
        }

        mutating func document() throws -> OfficeXML {
            _ = take("\u{feff}")
            // A processing instruction such as xml-stylesheet has the
            // same prefix as the declaration but does not declare encoding.
            if bytes.count > index + 5, [9, 10, 13, 32].contains(bytes[index + 5]), take("<?xml") {
                let declaration = try attributes()
                guard declaration["version"] == "1.0",
                      (declaration["encoding"] ?? "UTF-8").uppercased() == "UTF-8",
                      ["yes", "no"].contains(declaration["standalone"] ?? "no"),
                      declaration.keys.allSatisfy({ ["version", "encoding", "standalone"].contains($0) }),
                      take("?>") else { throw Failure.invalid }
            }
            repeat { space() } while try skipMarkup()
            let root = try element(depth: 1)
            repeat { space() } while try skipMarkup()
            guard index == bytes.count else { throw Failure.invalid }
            return root
        }
    }
}
