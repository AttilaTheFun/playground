import Foundation

/// The embedded TrueType subset is built once, with distinct glyph IDs
/// for each mapped character. Identity-H therefore works without a separate
/// CID-to-GID stream. ToUnicode restores searchable and selectable text.
enum OfficePDFScript {
    struct Glyph {
        let code: Int
        let advance: Int
    }

    private struct Record {
        let scalar: Int
        let advance: Int
    }

    private static let records: [Record] = {
        guard let data = OfficePDFTypeface.metrics, data.count.isMultiple(of: 4) else { return [] }
        return stride(from: 0, to: data.count, by: 4).map { i in
            let code = Int(data[i]) * 256 + Int(data[i + 1])
            let width = Int(data[i + 2]) * 256 + Int(data[i + 3])
            return Record(scalar: code, advance: width)
        }
    }()

    private static let mapping: [Int: Glyph] = {
        var values = [Int: Glyph]()
        for (id, record) in records.enumerated() where record.scalar != 0 {
            values[record.scalar] = Glyph(code: id, advance: record.advance)
        }
        return values
    }()

    static func glyph(_ point: Int) -> Glyph? {
        guard (0x370...0x52F).contains(point) || (0x1F00...0x1FFF).contains(point) else { return nil }
        return mapping[point]
    }

    private static var characterMap: Data {
        func hex(_ value: Int) -> String { String(String(65536 + value, radix: 16).dropFirst()) }
        var map = """
            /CIDInit /ProcSet findresource begin
            12 dict begin
            begincmap
            /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def
            /CMapName /ShakerFolio-UCS def
            /CMapType 2 def
            1 begincodespacerange
            <0000> <FFFF>
            endcodespacerange

            """
        let codes = records.indices.filter { records[$0].scalar != 0 }
        for start in stride(from: 0, to: codes.count, by: 100) {
            let batch = codes[start...].prefix(100)
            map += "\(batch.count) beginbfchar\n"
            for id in batch { map += "<\(hex(id))> <\(hex(records[id].scalar))>\n" }
            map += "endbfchar\n"
        }
        map += "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n"
        return Data(map.utf8)
    }

    static func embed(in writer: inout PDFWriter) throws -> Int {
        guard let data = OfficePDFTypeface.compressed, mapping.count == 658 else { throw PDFError.typeface }
        let program = try writer.stream("/Filter /FlateDecode /Length1 \(OfficePDFTypeface.length)", data)
        let characters = try writer.stream("", characterMap)
        let descriptor = writer.object("""
            << /Type /FontDescriptor /FontName /ShakerFolio-Regular /Flags 4
            /FontBBox [-569 -280 1403 1033] /Ascent 1069 /Descent -293 /CapHeight 714
            /ItalicAngle 0 /StemV 80 /FontFile2 \(program) 0 R >>
            """)
        let widths = records.map { String($0.advance) }.joined(separator: " ")
        let descendant = writer.object("""
            << /Type /Font /Subtype /CIDFontType2 /BaseFont /ShakerFolio-Regular
            /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >>
            /FontDescriptor \(descriptor) 0 R /CIDToGIDMap /Identity /W [0 [\(widths)]] >>
            """)
        return writer.object("""
            << /Type /Font /Subtype /Type0 /BaseFont /ShakerFolio-Regular /Encoding /Identity-H
            /DescendantFonts [\(descendant) 0 R] /ToUnicode \(characters) 0 R >>
            """)
    }
}
