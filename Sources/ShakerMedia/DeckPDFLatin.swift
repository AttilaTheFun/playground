/// A second single-byte encoding of each Helvetica style for Latin Extended-A.
/// The PDF reader resolves Adobe glyph names in its standard font substitute.
/// Mirror the unaccented advances so wrapping and cursor movement agree.
extension PDFFont {
    var latinFace: PDFFont {
        switch helvetica {
        case .bold: .latinBold
        case .italic: .latinItalic
        case .both: .latinBoth
        default: .latin
        }
    }

    var latinDefinition: String {
        let base: PDFFont = switch self {
        case .latinBold: .bold
        case .latinItalic: .italic
        case .latinBoth: .both
        default: .regular
        }
        let names = Self.latinNames.map { "/" + $0 }.joined()
        let widths = Self.latinNames.indices.map { String(base.latinAdvance($0)) }.joined(separator: " ")
        return """
            << /Type /Font /Subtype /Type1 /BaseFont /\(base.rawValue)
            /FirstChar 65 /LastChar \(64 + Self.latinNames.count) /Widths [\(widths)]
            /Encoding << /Type /Encoding /BaseEncoding /WinAnsiEncoding
            /Differences [65 \(names)] >> >>
            """
    }

    func latinAdvance(_ index: Int) -> Int {
        let name = Self.latinNames[index]
        let bold = self == .bold || self == .both
        switch name {
        case "IJ": return bold ? 834 : 735
        case "ij": return bold ? 556 : 444
        case "dcroat": return advance(100)
        case "dotlessi": return 278
        case "dcaron": return bold ? 743 : 643
        case "lcaron": return bold ? 382 : 299
        case "tcaron": return bold ? 389 : 317
        case "kgreenlandic": return advance(107)
        case "napostrophe": return bold ? 747 : 667
        default: return advance(Int(name.utf8.first!))
        }
    }

    // Entries in Unicode order, U+0100 through U+017F.
    private static let latinNames = """
        Amacron amacron Abreve abreve Aogonek aogonek Cacute cacute
        Ccircumflex ccircumflex Cdotaccent cdotaccent Ccaron ccaron Dcaron dcaron
        Dcroat dcroat Emacron emacron Ebreve ebreve Edotaccent edotaccent
        Eogonek eogonek Ecaron ecaron Gcircumflex gcircumflex Gbreve gbreve
        Gdotaccent gdotaccent Gcommaaccent gcommaaccent Hcircumflex hcircumflex Hbar hbar
        Itilde itilde Imacron imacron Ibreve ibreve Iogonek iogonek
        Idotaccent dotlessi IJ ij Jcircumflex jcircumflex Kcommaaccent kcommaaccent
        kgreenlandic Lacute lacute Lcommaaccent lcommaaccent Lcaron lcaron Ldot
        ldot Lslash lslash Nacute nacute Ncommaaccent ncommaaccent Ncaron
        ncaron napostrophe Eng eng Omacron omacron Obreve obreve
        Ohungarumlaut ohungarumlaut OE oe Racute racute Rcommaaccent rcommaaccent
        Rcaron rcaron Sacute sacute Scircumflex scircumflex Scedilla scedilla
        Scaron scaron Tcommaaccent tcommaaccent Tcaron tcaron Tbar tbar
        Utilde utilde Umacron umacron Ubreve ubreve Uring uring
        Uhungarumlaut uhungarumlaut Uogonek uogonek Wcircumflex wcircumflex Ycircumflex ycircumflex
        Ydieresis Zacute zacute Zdotaccent zdotaccent Zcaron zcaron longs
        """.split(whereSeparator: \.isWhitespace)
}
