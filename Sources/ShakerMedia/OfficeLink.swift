import Foundation

/// Passive link metadata. The editor never opens these destinations.
/// Internal links use one-based slide numbers, Word bookmark names or
/// worksheet locations. Only web and email use external relationships.
public enum OfficeLink: Equatable, Sendable {
    case web, email, slide(Int), bookmark(String), cell(String)

    public init?(_ value: String) {
        guard value.utf8.count <= 2048, value.unicodeScalars.allSatisfy({
            $0.value >= 32 && !($0.value >= 127 && $0.value <= 159) &&
                $0.value != 0xFFFE && $0.value != 0xFFFF && $0 != "\\"
        }) else { return nil }
        if value.hasPrefix("#slide:") {
            guard let number = Int(value.dropFirst(7)), number > 0,
                  value == "#slide:\(number)" else { return nil }
            self = .slide(number)
        } else if value.hasPrefix("#bookmark:") {
            let name = String(value.dropFirst(10))
            guard Self.validBookmark(name) else { return nil }
            self = .bookmark(name)
        } else if value.hasPrefix("#cell:") {
            let target = String(value.dropFirst(6))
            guard !target.isEmpty else { return nil }
            self = .cell(target) // Workbook checks sheet membership and A1 coordinates.
        } else {
            guard !value.contains(where: \.isWhitespace) else { return nil }
            if value.prefix(7).lowercased() == "mailto:" {
                guard Self.validMail(value.dropFirst(7)) else { return nil }
                self = .email
            } else {
                guard let url = URLComponents(string: value), ["http", "https"].contains(url.scheme?.lowercased()),
                      let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
                self = .web
            }
        }
    }

    public var isExternal: Bool {
        switch self {
        case .web, .email: true
        case .slide, .bookmark, .cell: false
        }
    }

    static func relationship(_ type: String?, is kind: String) -> Bool {
        type == "http://schemas.openxmlformats.org/officeDocument/2006/relationships/" + kind ||
        type == "http://purl.oclc.org/ooxml/officeDocument/relationships/" + kind
    }

    static func validBookmark(_ name: String) -> Bool {
        name.utf16.count <= 40 && (name.first?.isLetter == true || name.first == "_")
            && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    /// Accept one ordinary mailbox. No additional recipients, message
    /// bodies, attachments, arbitrary headers or encoded line breaks.
    private static func validMail(_ spec: Substring) -> Bool {
        let parts = spec.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let address = parts[0].split(separator: "@", omittingEmptySubsequences: false)
        guard address.count == 2, parts[0].utf8.count <= 254 else { return false }
        let local = address[0]
        func letterOrDigit(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
        guard !local.isEmpty, local.utf8.count <= 64, !local.hasPrefix("."), !local.hasSuffix("."),
              !local.contains(".."), local.allSatisfy({ letterOrDigit($0) || ".!$'*+-_~".contains($0) })
        else { return false }
        for label in address[1].split(separator: ".", omittingEmptySubsequences: false) {
            guard (1...63).contains(label.utf8.count), !label.hasPrefix("-"), !label.hasSuffix("-"),
                  label.allSatisfy({ letterOrDigit($0) || $0 == "-" }) else { return false }
        }
        guard parts.count == 2 else { return true }
        let query = parts[1]
        guard query.prefix(8).lowercased() == "subject=",
              !query.contains(where: { "&;#?".contains($0) }),
              let subject = String(query.dropFirst(8)).removingPercentEncoding else { return false }
        return subject.unicodeScalars.allSatisfy {
            $0.value >= 32 && !($0.value >= 127 && $0.value <= 159) && $0.value != 0x2028 && $0.value != 0x2029
        }
    }
}
