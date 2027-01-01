import Foundation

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
}
