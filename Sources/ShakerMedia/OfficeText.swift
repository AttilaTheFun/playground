import Foundation

/// An inline span of editable text. A nil attribute inherits its enclosing
/// paragraph or text box. Explicit false switches off an inherited style.
/// Sizes are points and colors are 24-bit RGB.
public struct TextRun: Equatable, Sendable, Hashable {
    public var text: String
    public var font: String?
    public var size: Double?
    public var bold: Bool?
    public var italic: Bool?
    public var underline: Bool?
    public var strike: Bool?
    public var color: UInt32?
    public var highlight: UInt32?
    /// Preserves the literal spelling, including percent-encoded mail subjects.
    public var link: String?

    public init(_ text: String, font: String? = nil, size: Double? = nil,
                bold: Bool? = nil, italic: Bool? = nil, underline: Bool? = nil,
                strike: Bool? = nil, color: UInt32? = nil, highlight: UInt32? = nil, link: String? = nil) {
        self.text = text
        self.font = font
        self.size = size
        self.bold = bold
        self.italic = italic
        self.underline = underline
        self.strike = strike
        self.color = color
        self.highlight = highlight
        self.link = link
    }

    public var destination: OfficeLink? { link.flatMap(OfficeLink.init) }

    /// Containers must also check their total text and run counts.
    public var isValid: Bool {
        if link != nil {
            switch destination {
            case .web, .email, .slide, .bookmark: break
            case .cell, nil: return false
            }
        }
        if let size, !(1...4000).contains(size) { return false }
        if let font, font.isEmpty || font.utf8.count > 256 ||
            !font.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 0xFFFE && $0.value != 0xFFFF }) { return false }
        return color ?? 0 <= 0xFFFFFF && highlight ?? 0 <= 0xFFFFFF &&
            text.utf8.count <= 512 * 1024 && text.unicodeScalars.allSatisfy {
                $0.value == 9 || $0.value == 10 || $0.value == 13 ||
                ($0.value >= 32 && $0.value != 0xFFFE && $0.value != 0xFFFF)
            }
    }
}
