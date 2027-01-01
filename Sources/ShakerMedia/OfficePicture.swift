import Foundation

/// An export copy in stored pixel order. Keep the encoded pixels and the
/// records needed to display them. The source in the project never changes.
@_spi(Office) public enum OfficePicture {
    struct Invalid: LocalizedError {
        let name: String
        var errorDescription: String? {
            "Couldn’t read \(name). Replace that picture before exporting."
        }
    }

    public static func export(_ data: Data, name: String) throws -> Data {
        guard (try? SlideElement.imageSize(data)) != nil else { throw Invalid(name: name) }
        let bytes = Array(data)
        let copy = bytes[0] == 255 ? jpeg(bytes) : png(bytes)
        guard let copy else { throw Invalid(name: name) }
        return copy
    }

    private static func jpeg(_ bytes: [UInt8]) -> Data? {
        var out = Data([255, 216])
        out.reserveCapacity(bytes.count)
        var cursor = 2
        var scanned = false
        while cursor < bytes.count {
            let start = cursor
            guard bytes[cursor] == 255 else { return nil }
            while cursor < bytes.count && bytes[cursor] == 255 { cursor += 1 }
            guard cursor < bytes.count else { return nil }
            let marker = bytes[cursor]
            cursor += 1
            if marker == 0xd9 {
                guard scanned else { return nil }
                out.append(contentsOf: bytes[start..<cursor])
                return out // Stop before any further pictures in a phone photo.
            }
            if marker == 1 { out.append(contentsOf: bytes[start..<cursor]); continue }
            guard marker != 0, !(0xd0...0xd8).contains(marker), bytes.count - cursor >= 2 else { return nil }
            let count = Int(bytes[cursor]) << 8 | Int(bytes[cursor + 1])
            guard count >= 2, count <= bytes.count - cursor else { return nil }
            let payload = bytes[(cursor + 2)..<(cursor + count)]
            cursor += count

            switch marker {
            case 0xe0 where payload.starts(with: "JFIF\0".utf8):
                guard payload.count >= 14 else { return nil }
                let i = payload.startIndex
                guard payload.count == 14 + 3 * Int(bytes[i + 12]) * Int(bytes[i + 13]) else { return nil }
                out.append(contentsOf: [255, 224, 0, 16])
                out.append(contentsOf: payload.prefix(12))
                out.append(contentsOf: [0, 0]) // Same density, no embedded thumbnail.
            case 0xe2 where payload.count >= 14 && payload.starts(with: "ICC_PROFILE\0".utf8),
                 0xee where payload.count == 12 && payload.starts(with: "Adobe".utf8):
                out.append(contentsOf: bytes[start..<cursor])
            case 0xe0...0xef, 0xfe:
                break
            case 0xda:
                // A progressive JPEG can have metadata between scans. Stuffed
                // FF bytes and restart markers belong to the compressed scan.
                let first = cursor
                while cursor < bytes.count {
                    if bytes[cursor] != 255 { cursor += 1; continue }
                    let prefix = cursor
                    while cursor < bytes.count && bytes[cursor] == 255 { cursor += 1 }
                    guard cursor < bytes.count else { return nil }
                    if bytes[cursor] != 0 && !(0xd0...0xd7).contains(bytes[cursor]) {
                        cursor = prefix
                        break
                    }
                    cursor += 1
                }
                guard count >= 8, cursor > first else { return nil }
                scanned = true
                out.append(contentsOf: bytes[start..<cursor])
            default:
                out.append(contentsOf: bytes[start..<cursor])
            }
        }
        return nil
    }

    private static let appearance: Set<String> = ["tRNS", "gAMA", "cHRM", "sRGB", "iCCP", "sBIT", "pHYs", "cICP"]

    private static func png(_ bytes: [UInt8]) -> Data? {
        var out = Data(bytes.prefix(8))
        out.reserveCapacity(bytes.count)
        var offset = 8
        var hasData = false, endedData = false, hasPalette = false
        for _ in 0..<4096 {
            guard let chunk = OfficePNGChunk(bytes, offset: offset) else { return nil }
            if chunk.name != "IDAT", hasData { endedData = true }
            switch chunk.name {
            case "IHDR":
                guard offset == 8, chunk.size == 13 else { return nil }
            case "PLTE":
                guard !hasPalette, !hasData, (3...768).contains(chunk.size), chunk.size % 3 == 0 else { return nil }
                hasPalette = true
            case "IDAT":
                guard !endedData, bytes[25] != 3 || hasPalette else { return nil }
                hasData = true
            case "IEND":
                guard hasData, chunk.size == 0 else { return nil }
                out.append(contentsOf: bytes[offset..<chunk.next])
                return out
            default:
                guard bytes[offset + 4] & 32 != 0 else { return nil } // Unknown critical chunk.
                if !appearance.contains(chunk.name) { offset = chunk.next; continue }
            }
            out.append(contentsOf: bytes[offset..<chunk.next])
            offset = chunk.next
        }
        return nil
    }
}

/// Validate the framing and CRC even for chunks that won't be copied.
struct OfficePNGChunk {
    let name: String
    let size: Int
    let next: Int

    init?(_ bytes: [UInt8], offset: Int) {
        func word(_ start: Int) -> UInt32 {
            bytes[start..<(start + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        guard offset >= 0, bytes.count - offset >= 12, let count = Int(exactly: word(offset)),
              count <= bytes.count - offset - 12 else { return nil }
        let start = offset + 4, end = offset + 8 + count
        let type = bytes[start..<(start + 4)]
        guard type.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }),
              bytes[offset + 6] & 32 == 0, OfficeArchive.checksum(bytes[start..<end]) == word(end) else { return nil }
        name = String(decoding: type, as: UTF8.self)
        size = count
        next = end + 4
    }
}
