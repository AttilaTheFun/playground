import Foundation

/// PDF standard fonts avoid any dependency on the machine doing the export.
/// Greek and Cyrillic are embedded. CJK uses the reader’s character maps.
enum PDFFont: String, CaseIterable {
    case regular = "Helvetica", bold = "Helvetica-Bold"
    case italic = "Helvetica-Oblique", both = "Helvetica-BoldOblique"
    case times = "Times-Roman", timesBold = "Times-Bold"
    case timesItalic = "Times-Italic", timesBoth = "Times-BoldItalic"
    case courier = "Courier", courierBold = "Courier-Bold"
    case courierItalic = "Courier-Oblique", courierBoth = "Courier-BoldOblique"
    case latin, latinBold, latinItalic, latinBoth
    case symbol = "Symbol", extended = "Extended", marks = "ZapfDingbats"
    case chinese = "STSong-Light", japanese = "HeiseiKakuGo-W5", korean = "HYGoThic-Medium"

    func embed(in writer: inout PDFWriter) throws -> Int {
        let map: String, ordering: String, supplement: Int
        switch self {
        case .latin, .latinBold, .latinItalic, .latinBoth: return writer.object(latinDefinition)
        case .extended: return try OfficePDFScript.embed(in: &writer)
        case .chinese: (map, ordering, supplement) = ("UniGB", "GB1", 4)
        case .japanese: (map, ordering, supplement) = ("UniJIS", "Japan1", 5)
        case .korean: (map, ordering, supplement) = ("UniKS", "Korea1", 2)
        default:
            let encoding = self == .symbol || self == .marks ? "" : " /Encoding /WinAnsiEncoding"
            return writer.object("<< /Type /Font /Subtype /Type1 /BaseFont /\(rawValue)\(encoding) >>")
        }
        return writer.object("""
            << /Type /Font /Subtype /Type0 /BaseFont /\(rawValue) /Encoding /\(map)-UCS2-H
            /DescendantFonts [<< /Type /Font /Subtype /CIDFontType0 /BaseFont /\(rawValue)
            /CIDSystemInfo << /Registry (Adobe) /Ordering (\(ordering)) /Supplement \(supplement) >>
            /DW 1000 /FontDescriptor << /Type /FontDescriptor /FontName /\(rawValue)
            /Flags 4 /FontBBox [-100 -250 1100 1000] /Ascent 880 /Descent -120
            /ItalicAngle 0 /CapHeight 700 /StemV 80 >> >>] >>
            """)
    }

    // Helvetica advances in 1/1000 em, in WinAnsi order starting at space.
    // Oblique and upright faces use the same advances.
    private static let plain: [Int] = [
        278,278,355,556,556,889,667,191,333,333,389,584,278,333,278,278,
        556,556,556,556,556,556,556,556,556,556,278,278,584,584,584,556,
        1015,667,667,722,722,667,611,778,722,278,500,667,556,833,722,778,
        667,778,722,667,611,722,667,944,667,667,611,278,278,278,469,556,
        333,556,556,500,556,556,278,556,556,222,222,500,222,833,556,556,
        556,556,333,500,278,556,500,722,500,500,500,334,260,334,584,0,
        556,0,222,556,333,1000,556,556,333,1000,667,333,1000,0,611,0,
        0,222,222,333,333,350,556,1000,333,1000,500,333,944,0,500,667,
        278,333,556,556,556,556,260,556,333,737,370,556,584,333,737,333,
        400,584,333,333,333,556,537,278,333,333,365,556,834,834,834,611,
        667,667,667,667,667,667,1000,722,667,667,667,667,278,278,278,278,
        722,722,778,778,778,778,778,584,778,722,722,722,722,667,667,611,
        556,556,556,556,556,556,889,500,556,556,556,556,278,278,278,278,
        556,556,556,556,556,556,556,584,611,556,556,556,556,500,556,500,
    ]
    private static let heavy: [Int] = [
        278,333,474,556,556,889,722,238,333,333,389,584,278,333,278,278,
        556,556,556,556,556,556,556,556,556,556,333,333,584,584,584,611,
        975,722,722,722,722,667,611,778,722,278,556,722,611,833,722,778,
        667,778,722,667,611,722,667,944,667,667,611,333,278,333,584,556,
        333,556,611,556,611,556,333,611,611,278,278,556,278,889,611,611,
        611,611,389,556,333,611,556,778,556,556,500,389,280,389,584,0,
        556,0,278,556,500,1000,556,556,333,1000,667,333,1000,0,611,0,
        0,278,278,500,500,350,556,1000,333,1000,556,333,944,0,500,667,
        278,333,556,556,556,556,280,556,333,737,370,556,584,333,737,333,
        400,584,333,333,333,611,556,278,333,333,365,556,834,834,834,611,
        722,722,722,722,722,722,1000,722,667,667,667,667,278,278,278,278,
        722,722,778,778,778,778,778,584,778,722,722,722,722,667,667,611,
        556,556,556,556,556,556,889,556,556,556,556,556,278,278,278,278,
        611,611,611,611,611,611,611,584,611,611,611,611,611,556,611,556,
    ]

    func advance(_ code: Int) -> Int {
        switch self {
        case .courier, .courierBold, .courierItalic, .courierBoth: return 600
        case .times, .timesBold, .timesItalic, .timesBoth: return timesAdvance(code)
        default: break
        }
        return (self == .bold || self == .both ? Self.heavy : Self.plain)[code - 32]
    }
}

struct PDFGlyph {
    let font: PDFFont
    let code: Int
    let advance: Int
    var original: Unicode.Scalar?

    private static let punctuation: [Unicode.Scalar: Int] = {
        var codes = [Unicode.Scalar: Int]()
        for (index, scalar) in "€_‚ƒ„…†‡ˆ‰Š‹Œ_Ž__‘’“”•–—˜™š›œ_žŸ".unicodeScalars.enumerated() where scalar != "_" {
            codes[scalar] = index + 128
        }
        return codes
    }()

    // Code and advance in the standard Symbol and Zapf Dingbats fonts.
    private static let symbols: [Unicode.Scalar: (Int, Int)] = [
        "←": (172,987), "↑": (173,603), "→": (174,987), "↓": (175,603), "↔": (171,1042),
        "⇐": (220,987), "⇑": (221,603), "⇒": (222,987), "⇓": (223,603), "⇔": (219,1042),
        "−": (45,549), "≠": (185,549), "≤": (163,549), "≥": (179,549), "≈": (187,549),
        "≡": (186,549), "∞": (165,713), "√": (214,549), "∑": (229,713), "∫": (242,274),
        "∏": (213,823), "∂": (182,494), "∇": (209,713), "∈": (206,713), "∅": (198,823),
    ]
    private static let checks: [Unicode.Scalar: (Int, Int)] = [
        "✓": (51,755), "✔": (52,846), "✗": (55,571), "✘": (56,677),
    ]

    init(_ scalar: Unicode.Scalar, face: PDFFont) {
        let value = Int(scalar.value)
        if let mapped = Self.punctuation[scalar] {
            font = face
            code = mapped
            advance = face.advance(mapped)
        } else if (32...126).contains(value) || (160...255).contains(value) {
            font = face
            code = value
            advance = face.advance(value)
        } else if (0x100...0x17F).contains(value) {
            font = face.latinFace
            code = 65 + value - 0x100
            advance = face.helvetica.latinAdvance(value - 0x100)
            original = scalar
        } else if let check = Self.checks[scalar] {
            font = .marks
            (code, advance) = check
            original = scalar
        } else if let symbol = Self.symbols[scalar] {
            font = .symbol
            (code, advance) = symbol
            original = scalar
        } else if let mapped = OfficePDFScript.glyph(value) {
            font = .extended
            code = mapped.code
            advance = mapped.advance
        } else {
            switch value {
            case 0x3000...0x303F, 0x3400...0x9FFF, 0xFF01...0xFF5E: font = .chinese
            case 0x3040...0x30FF: font = .japanese
            case 0xAC00...0xD7A3: font = .korean
            default:
                font = face
                code = 63
                advance = face.advance(63)
                original = scalar
                return
            }
            code = value
            advance = 1000
            original = scalar
        }
    }

    var hex: String {
        let digits = String(code, radix: 16)
        return String(repeating: "0", count: (font == .extended || code > 255 ? 4 : 2) - digits.count) + digits
    }
}
