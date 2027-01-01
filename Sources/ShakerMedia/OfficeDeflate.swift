import Foundation

/// One raw DEFLATE stream (RFC 1951) or zlib stream (RFC 1950).
/// The caller can further restrict output to the size declared by a container.
@_spi(Office) public struct OfficeDeflate {
    private static let maximumInput = 32 * 1024 * 1024
    private static let maximumOutput = 64 * 1024 * 1024
    private let bytes: [UInt8]
    private let limit: Int
    private let window: Int
    private var bit = 0

    private init(_ data: Data, window: Int) throws {
        guard data.count <= Self.maximumInput else { throw Failure.limit }
        self.window = window
        self.limit = data.count * 8
        // Up to three lookahead bytes for unaligned reads at the end.
        var bytes = [UInt8]()
        bytes.reserveCapacity(data.count + 3)
        bytes.append(contentsOf: data)
        bytes += [0, 0, 0]
        self.bytes = bytes
    }

    public static func inflate(_ data: Data, limit: Int) throws -> Data {
        var blocks = 8192
        return try inflate(data, limit: limit, remainingBlocks: &blocks)
    }

    static func inflate(_ data: Data, limit: Int, remainingBlocks: inout Int) throws -> Data {
        var decoder = try Self(data, window: 32_768)
        return Data(try decoder.decode(maximum: limit, remainingBlocks: &remainingBlocks))
    }

    public static func inflateZlib(_ data: Data, limit: Int) throws -> Data {
        guard data.count >= 8, data.count <= maximumInput else { throw Failure.invalid }
        let first = data[data.startIndex], second = data[data.startIndex + 1]
        guard first & 15 == 8, first >> 4 <= 7, second & 32 == 0,
              (Int(first) * 256 + Int(second)) % 31 == 0 else { throw Failure.invalid }
        var decoder = try Self(data.dropFirst(2).dropLast(4), window: 1 << (8 + (first >> 4)))
        var blocks = 8192
        let output = try decoder.decode(maximum: limit, remainingBlocks: &blocks)
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in output {
            a = (a + UInt32(byte)) % 65_521
            b = (b + a) % 65_521
        }
        let adler = data.suffix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard adler == (b << 16 | a) else { throw Failure.invalid }
        return Data(output)
    }

    private enum Failure: LocalizedError {
        case invalid, limit
        var errorDescription: String? {
            switch self {
            case .invalid: "The compressed data is damaged or incomplete."
            case .limit: "The compressed data exceeds the decoding limits."
            }
        }
    }

    private mutating func bits(_ count: Int) throws -> Int {
        guard bit + count <= limit else { throw Failure.invalid }
        let index = bit >> 3
        let word = Int(bytes[index]) | Int(bytes[index + 1]) << 8 | Int(bytes[index + 2]) << 16
        let value = (word >> (bit & 7)) & ((1 << count) - 1)
        bit += count
        return value
    }

    /// Canonical prefix codes grouped by bit length. An empty distance
    /// alphabet is legal for literal-only streams but cannot match a code.
    private struct Alphabet {
        let counts: [Int]
        let symbols: [Int]

        init(_ lengths: [Int], complete: Bool = false) throws {
            var counts = [Int](repeating: 0, count: 16)
            for n in lengths where n > 0 { counts[n] += 1 }
            var free = 1
            var starts = counts
            for length in 1...15 {
                free = free * 2 - counts[length]
                guard free >= 0 else { throw Failure.invalid }
                starts[length] = starts[length - 1] + counts[length - 1]
            }
            let total = starts[15] + counts[15]
            guard free == 0 || (!complete && total == counts[1]) else { throw Failure.invalid }
            var symbols = [Int](repeating: 0, count: total)
            for (symbol, n) in lengths.enumerated() where n > 0 {
                symbols[starts[n]] = symbol
                starts[n] += 1
            }
            self.counts = counts
            self.symbols = symbols
        }
    }

    private mutating func symbol(_ alphabet: Alphabet) throws -> Int {
        var code = 0, offset = 0
        for length in 1...15 {
            guard bit < limit else { throw Failure.invalid }
            code = (code << 1) | Int((bytes[bit >> 3] >> (bit & 7)) & 1)
            bit += 1
            let count = alphabet.counts[length]
            if code < count { return alphabet.symbols[offset + code] }
            offset += count
            code -= count
        }
        throw Failure.invalid
    }

    private mutating func dynamic() throws -> (Alphabet, Alphabet) {
        let literals = try bits(5) + 257, distances = try bits(5) + 1
        guard literals <= 286, distances <= 30 else { throw Failure.invalid }
        let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        var sizes = [Int](repeating: 0, count: 19)
        for position in order.prefix(try bits(4) + 4) { sizes[position] = try bits(3) }
        let codes = try Alphabet(sizes, complete: true)
        var lengths = [Int]()
        let total = literals + distances
        while lengths.count < total {
            let next = try symbol(codes)
            let length: Int, count: Int
            switch next {
            case 16:
                guard let last = lengths.last else { throw Failure.invalid }
                length = last
                count = try bits(2) + 3
            case 17: length = 0; count = try bits(3) + 3
            case 18: length = 0; count = try bits(7) + 11
            default: length = next; count = 1
            }
            guard count <= total - lengths.count else { throw Failure.invalid }
            lengths.append(contentsOf: repeatElement(length, count: count))
        }
        guard lengths[256] != 0 else { throw Failure.invalid }
        return try (Alphabet(Array(lengths.prefix(literals))), Alphabet(Array(lengths.dropFirst(literals))))
    }

    private static let lengths = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35,
                                  43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let distances = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
                                    257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]

    private mutating func decode(maximum expected: Int, remainingBlocks: inout Int) throws -> [UInt8] {
        guard expected >= 0, expected <= Self.maximumOutput else {
            throw Failure.limit
        }
        var output = [UInt8]()
        output.reserveCapacity(min(expected, 65_536))
        var fixed: (Alphabet, Alphabet)?
        // Bound work even for empty blocks containing new code tables.
        while remainingBlocks > 0 {
            remainingBlocks -= 1
            let final = try bits(1)
            let type = try bits(2)
            if type == 0 {
                bit = (bit + 7) & ~7
                let count = try bits(16)
                guard try bits(16) == (count ^ 65535), count <= expected - output.count,
                      bit + count * 8 <= limit else { throw Failure.invalid }
                let start = bit / 8
                output.append(contentsOf: bytes[start..<(start + count)])
                bit += count * 8
            } else {
                let literal: Alphabet, distance: Alphabet
                switch type {
                case 1:
                    if let fixed { (literal, distance) = fixed }
                    else {
                        literal = try Alphabet((0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 })
                        distance = try Alphabet([Int](repeating: 5, count: 32))
                        fixed = (literal, distance)
                    }
                case 2: (literal, distance) = try dynamic()
                default: throw Failure.invalid
                }
                while true {
                    let code = try symbol(literal)
                    if code == 256 { break }
                    if code < 256 {
                        guard output.count < expected else { throw Failure.invalid }
                        output.append(UInt8(code))
                    } else {
                        guard code <= 285 else { throw Failure.invalid }
                        let i = code - 257
                        let count = try Self.lengths[i] + bits(i == 28 ? 0 : max(0, i / 4 - 1))
                        let j = try symbol(distance)
                        guard j < Self.distances.count else { throw Failure.invalid }
                        let back = try Self.distances[j] + bits(max(0, j / 2 - 1))
                        guard back <= output.count, back <= window, count <= expected - output.count
                        else { throw Failure.invalid }
                        for _ in 0..<count { output.append(output[output.count - back]) }
                    }
                }
            }
            if final == 1 {
                guard (bit + 7) / 8 == limit / 8 else { throw Failure.invalid }
                return output
            }
        }
        throw Failure.limit
    }
}
