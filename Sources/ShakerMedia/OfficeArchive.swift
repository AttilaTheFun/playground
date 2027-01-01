import Foundation

// Foundation number formatting isn't available in the browser. Keep the
// exact counts readable even when just one byte puts a file over budget.
func officeCount(_ count: some BinaryInteger) -> String {
    let digits = String(count)
    var result = ""
    for (i, digit) in digits.enumerated() {
        if i > 0, (digits.count - i).isMultiple(of: 3) { result += "," }
        result.append(digit)
    }
    return result
}

/// A bounded, in-memory ZIP for Office parts. No extraction to the filesystem.
/// Read single-disk ZIP32 with stored or deflated entries. Write deterministic
/// stored entries, which any ordinary ZIP or Office reader can open.
@_spi(Office) public enum OfficeArchive {
    private static let archiveLimit = 32 * 1024 * 1024
    private static let expandedLimit = 64 * 1024 * 1024
    private static let entryLimit = 4096

    private enum Failure: LocalizedError {
        case invalid, path, limit, file(Int64), expanded(Int64), entries(Int)
        var errorDescription: String? {
            switch self {
            case .invalid: "The Office archive is damaged or uses an unsupported ZIP format."
            case .path: "An Office part has an unsafe or ambiguous path."
            case .limit: "The Office archive has too many nested folders or very long paths."
            case .file(let bytes):
                "The Office file is \(officeCount(bytes)) bytes. Choose a file up to 32 MiB."
            case .expanded(let bytes):
                "The Office file expands to \(officeCount(bytes)) bytes. Keep all parts together within 64 MiB after decompression."
            case .entries(let count):
                "The Office file contains \(officeCount(count)) entries. Keep up to \(officeCount(entryLimit))."
            }
        }
    }

    private static let crcTable: [UInt32] = (0..<256).map {
        var c = UInt32($0)
        for _ in 0..<8 { c = (c >> 1) ^ (c & 1 == 0 ? 0 : 0xedb8_8320) }
        return c
    }

    static func checksum(_ bytes: some Sequence<UInt8>) -> UInt32 {
        var crc = UInt32.max
        for byte in bytes { crc = crcTable[Int((crc ^ UInt32(byte)) & 255)] ^ (crc >> 8) }
        return ~crc
    }

    private static func crc32(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { checksum($0) }
    }

    // Part names are package-relative URI paths. Preserve escaped names for
    // dictionary lookup, but reject hidden separators and traversal segments.
    private static func components(_ path: String) throws -> [Substring] {
        guard path.utf8.count <= 1024 else { throw Failure.limit }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count <= 64 else { throw Failure.limit }
        for part in parts {
            guard let decoded = String(part).removingPercentEncoding, !decoded.isEmpty,
                  decoded != ".", decoded != "..", !decoded.hasSuffix("."), !decoded.hasSuffix(" "),
                  !decoded.utf8.contains(where: { $0 < 32 || $0 == 127 || $0 == 47 || $0 == 92 || $0 == 58 }),
                  !part.contains("?"), !part.contains("#")
            else { throw Failure.path }
        }
        return parts
    }

    /// Resolve an internal relationship against its source part (not the
    /// .rels file). Pass an empty source for package-level relationships.
    public static func resolve(_ target: String, relativeTo part: String) throws -> String {
        guard !target.isEmpty, target.utf8.count <= 1024 else { throw Failure.path }
        var base = [Substring]()
        if !part.isEmpty { base = Array(try components(part).dropLast()) }
        var path = target[...]
        if path.first == "/" {
            path = path.dropFirst()
            base.removeAll()
        }
        let pieces = path.split(separator: "/", omittingEmptySubsequences: false)
        guard pieces.last != ".", pieces.last != ".." else { throw Failure.path }
        for piece in pieces {
            switch piece {
            case ".": continue
            case "..": guard base.popLast() != nil else { throw Failure.path }
            case "": throw Failure.path
            default:
                // Validate even segments removed by a subsequent "..".
                _ = try components(String(piece))
                base.append(piece)
            }
        }
        let result = base.joined(separator: "/")
        _ = try components(result)
        return result
    }

    private struct Paths {
        var files = Set<String>(), folders = Set<String>(), explicitFolders = Set<String>()
        // Nested paths share prefixes. Bound their combined storage even
        // if thousands of entries each describe a different deep tree.
        var prefixBytes = 4 * 1024 * 1024

        mutating func add(_ name: String, directory: Bool = false) throws {
            let path = directory ? String(name.dropLast()) : name
            let parts = try components(path)
            var prefix = ""
            for part in parts.dropLast() {
                prefix += part.lowercased()
                guard !files.contains(prefix) else { throw Failure.path }
                if folders.insert(prefix).inserted {
                    prefixBytes -= prefix.utf8.count
                    guard prefixBytes >= 0 else { throw Failure.limit }
                }
                prefix += "/"
            }
            let key = path.lowercased()
            if directory {
                guard !files.contains(key), explicitFolders.insert(key).inserted else { throw Failure.path }
                folders.insert(key)
            } else {
                guard !folders.contains(key), files.insert(key).inserted else { throw Failure.path }
            }
        }
    }

    private struct Entry {
        let offset: Int
        let name: String
        let flags: Int
        let method: Int
        let crc: UInt32
        let compressed: Int
        let expanded: Int

        // The central directory supplies the sizes even for streaming ZIPs.
        // Validate each local record against the next offset before inflating.
        func payload(_ bytes: [UInt8], end: Int) throws -> Range<Int> {
            guard offset <= end - 30, bytes.word(offset) == 0x0403_4b50,
                  bytes.short(offset + 6) == flags, bytes.short(offset + 8) == method,
                  bytes.short(offset + 26) == name.utf8.count else { throw Failure.invalid }
            let nameEnd = offset + 30 + name.utf8.count
            let start = nameEnd + bytes.short(offset + 28)
            guard compressed <= end - start,
                  bytes[(offset + 30)..<nameEnd].elementsEqual(name.utf8) else { throw Failure.invalid }
            let stop = start + compressed
            let streaming = flags & 8 != 0
            func matches(_ index: Int, allowZero: Bool) -> Bool {
                let hash = bytes.word(index), size = bytes.size(index + 4), count = bytes.size(index + 8)
                return (hash == crc || allowZero && hash == 0)
                    && (size == compressed || allowZero && size == 0)
                    && (count == expanded || allowZero && count == 0)
            }
            guard matches(offset + 14, allowZero: streaming) else { throw Failure.invalid }
            if streaming {
                guard end - stop == 12 || (end - stop == 16 && bytes.word(stop) == 0x0807_4b50),
                      matches(end - 12, allowZero: false) else { throw Failure.invalid }
            } else if stop != end { throw Failure.invalid }
            return start..<stop
        }
    }

    public static func read(_ data: Data) throws -> [String: Data] {
        guard data.count <= archiveLimit else { throw Failure.file(Int64(data.count)) }
        guard data.count >= 22 else { throw Failure.invalid }
        let bytes = Array(data)
        let search = stride(from: bytes.count - 22, through: max(0, bytes.count - 22 - 65_535), by: -1)
        guard let end = search.first(where: {
            bytes.word($0) == 0x0605_4b50 && $0 + 22 + bytes.short($0 + 20) == bytes.count
        }), bytes.word(end + 4) == 0, bytes.short(end + 8) == bytes.short(end + 10)
        else { throw Failure.invalid }
        let count = bytes.short(end + 10), central = bytes.size(end + 16)
        guard count <= entryLimit else { throw Failure.entries(count) }
        guard bytes.size(end + 12) == end - central else { throw Failure.invalid }

        // At most 4,096 ZIP32 counts fit in Int64 even on wasm32. Check
        // their exact total before reading or inflating any payload.
        var cursor = central, expandedBytes: Int64 = 0
        var paths = Paths(), entries = [Entry]()
        for _ in 0..<count {
            guard cursor <= end - 46, bytes.word(cursor) == 0x0201_4b50, bytes.short(cursor + 34) == 0
            else { throw Failure.invalid }
            let flags = bytes.short(cursor + 8), method = bytes.short(cursor + 10)
            let length = bytes.short(cursor + 28), start = cursor + 46
            let next = start + length + bytes.short(cursor + 30) + bytes.short(cursor + 32)
            guard flags & ~0x080e == 0, method == 0 || method == 8, length <= 1024, next <= end,
                  let name = String(validating: bytes[start..<(start + length)], as: UTF8.self)
            else { throw Failure.invalid }
            let directory = name.hasSuffix("/")
            try paths.add(name, directory: directory)
            let expanded = bytes.size(cursor + 24), compressed = bytes.size(cursor + 20)
            let kind = bytes.short(cursor + 40) >> 12
            guard kind == 0 || kind == (directory ? 4 : 8), !directory || expanded == 0,
                  method != 0 || compressed == expanded else { throw Failure.invalid }
            expandedBytes += Int64(bytes.word(cursor + 24))
            entries.append(Entry(offset: bytes.size(cursor + 42), name: name, flags: flags, method: method,
                                 crc: bytes.word(cursor + 16), compressed: compressed, expanded: expanded))
            cursor = next
        }
        guard cursor == end else { throw Failure.invalid }
        guard expandedBytes <= expandedLimit else { throw Failure.expanded(expandedBytes) }
        entries.sort { $0.offset < $1.offset }
        guard (entries.first?.offset ?? central) == 0 else { throw Failure.invalid }

        var result = [String: Data]()
        var remainingBlocks = 32_768
        for (i, entry) in entries.enumerated() {
            let bound = i + 1 < entries.count ? entries[i + 1].offset : central
            guard bound <= central else { throw Failure.invalid }
            let payload = try entry.payload(bytes, end: bound)
            let input = Data(bytes[payload])
            let output = entry.method == 8
                ? try OfficeDeflate.inflate(input, limit: entry.expanded, remainingBlocks: &remainingBlocks)
                : input
            guard output.count == entry.expanded, crc32(output) == entry.crc else { throw Failure.invalid }
            if !entry.name.hasSuffix("/") { result[entry.name] = output }
        }
        return result
    }

    public static func write(_ parts: [String: Data]) throws -> Data {
        guard parts.count <= entryLimit else { throw Failure.entries(parts.count) }
        var paths = Paths(), size: Int64 = 22
        for (name, data) in parts {
            try paths.add(name)
            guard data.count <= archiveLimit else { throw Failure.file(Int64(data.count)) }
            size += Int64(76 + 2 * name.utf8.count) + Int64(data.count)
        }
        guard size <= archiveLimit else { throw Failure.file(size) }
        var output = Data(), directory = Data()
        output.reserveCapacity(Int(size))
        for (name, data) in parts.sorted(by: { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }) {
            let offset = output.count
            var header = Data()
            // ZIP 2.0, UTF-8, stored, midnight on 1980-01-01.
            for field in [20, 0x0800, 0, 0, 33] { header.appendShort(field) }
            header.appendWord(crc32(data))
            header.appendWord(UInt32(data.count))
            header.appendWord(UInt32(data.count))
            header.appendShort(name.utf8.count)
            header.appendShort(0)
            output.appendWord(0x0403_4b50)
            output.append(header)
            output.append(contentsOf: name.utf8)
            output.append(data)
            directory.appendWord(0x0201_4b50)
            directory.appendShort(20)
            directory.append(header)
            directory.append(contentsOf: repeatElement(UInt8(0), count: 10))
            directory.appendWord(UInt32(offset))
            directory.append(contentsOf: name.utf8)
        }
        let start = output.count
        output.append(directory)
        output.appendWord(0x0605_4b50)
        output.appendWord(0)
        output.appendShort(parts.count)
        output.appendShort(parts.count)
        output.appendWord(UInt32(directory.count))
        output.appendWord(UInt32(start))
        output.appendShort(0)
        return output
    }
}

private extension Array where Element == UInt8 {
    func short(_ index: Int) -> Int { Int(self[index]) | Int(self[index + 1]) << 8 }
    func word(_ index: Int) -> UInt32 { UInt32(short(index)) | UInt32(short(index + 2)) << 16 }
    // Saturate out-of-range ZIP32 sizes on wasm32. Every size/offset must
    // fit the remaining input or output budget before use in an addition.
    func size(_ index: Int) -> Int { Int(clamping: word(index)) }
}

private extension Data {
    mutating func appendShort(_ value: Int) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }

    mutating func appendWord(_ value: UInt32) {
        appendShort(Int(value & 0xffff))
        appendShort(Int(value >> 16))
    }
}
