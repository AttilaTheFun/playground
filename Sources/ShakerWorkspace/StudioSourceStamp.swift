import Foundation

/// A stable change detector, shared with the standalone Studio exporter.
/// This is not authentication. The host always derives edit authority from
/// the current source and independently checks the data and mesh budgets.
public struct StudioSourceStamp: Codable, Equatable, Sendable {
    private let digest: UInt64
    private let skeleton: UInt64?
    private let numbers: [UInt64]?

    public init(_ source: String, model: Bool) {
        digest = Self.fingerprint(source.utf8)
        if model {
            let tokens = Self.scan(source)
            skeleton = tokens.skeleton
            numbers = tokens.numbers
        } else {
            skeleton = nil
            numbers = nil
        }
    }

    func matches(_ source: String, allowing ranges: Set<Range<Int>> = []) -> Bool {
        if Self.fingerprint(source.utf8) == digest { return true }
        guard !ranges.isEmpty, let skeleton, let numbers else { return false }
        let current = Self.scan(source)
        guard current.skeleton == skeleton, current.numbers.count == numbers.count else { return false }
        return numbers.indices.allSatisfy {
            numbers[$0] == current.numbers[$0] || ranges.contains(current.ranges[$0])
        }
    }

    // FNV-1a over exact UTF-8 bytes, independent of Swift's randomized Hasher.
    private static func fingerprint(_ bytes: some Sequence<UInt8>) -> UInt64 {
        bytes.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }

    /// The exporter does not parse Swift. Split decimal runs even in comments
    /// and identifiers. A changed run is accepted only when its entire UTF-8
    /// span belongs to a field validated by the host's Swift scanner.
    private static func scan(_ source: String) -> (skeleton: UInt64, numbers: [UInt64], ranges: [Range<Int>]) {
        let text = Array(source.utf8)
        var bytes = [UInt8]()
        var numbers = [UInt64]()
        var ranges = [Range<Int>]()
        var i = 0
        func digit(_ p: Int) -> Bool { p < text.count && (48...57).contains(text[p]) }
        func sign(_ p: Int) -> Bool { p < text.count && (text[p] == 43 || text[p] == 45) }
        while i < text.count {
            guard digit(i) || (sign(i) && digit(i + 1)) else {
                bytes.append(text[i])
                i += 1
                continue
            }
            let start = i
            if sign(i) { i += 1 }
            while digit(i) { i += 1 }
            if i < text.count, text[i] == 46, digit(i + 1) {
                i += 1
                while digit(i) { i += 1 }
            }
            if i < text.count, text[i] == 69 || text[i] == 101 {
                let exponent = i + (sign(i + 1) ? 2 : 1)
                if digit(exponent) {
                    i = exponent
                    while digit(i) { i += 1 }
                }
            }
            bytes.append(255) // Cannot occur in well-formed UTF-8.
            numbers.append(fingerprint(text[start..<i]))
            ranges.append(start..<i)
        }
        return (fingerprint(bytes), numbers, ranges)
    }
}
