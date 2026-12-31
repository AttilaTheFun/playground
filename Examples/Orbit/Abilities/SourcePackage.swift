import Foundation

/// Write a small, deterministic, uncompressed ZIP from the shipped text
/// catalog. Only one reviewed Swift file and generated settings can vary.
enum SourcePackage {
    private static let crcTable: [UInt32] = (0..<256).map { byte in
        var value = UInt32(byte)
        for _ in 0..<8 { value = (value >> 1) ^ ((value & 1) == 0 ? 0 : 0xedb88320) }
        return value
    }

    static func archive(_ files: [String: String], remix: FlightRemix) -> Data? {
        let settings = OrbitOpeningSettings.path
        guard files["Package.swift"] != nil, files[FlightRemix.path] != nil,
              files[settings] != nil, files.count <= 1024, remix.fragment() != nil else { return nil }
        var output = Data(), index = Data()
        func little(_ value: UInt32) -> [UInt8] {
            (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }
        func short(_ value: Int) -> [UInt8] {
            [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
        }
        for path in files.keys.sorted() {
            guard (path.hasPrefix("Orbit/") && path.hasSuffix(".swift"))
                    || path == "Package.swift" || path == "LICENSE" || path == "OrbitCredits.txt",
                path.utf8.count <= 240, path.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                !path.contains("\\"), !path.contains(":"), !path.utf8.contains(0), let original = files[path]
            else { return nil }
            let text: String
            if path == FlightRemix.path { text = remix.source }
            else if path == settings && !remix.tuning.isEmpty { text = remix.setup }
            else { text = original }
            guard text.utf8.count <= 1_000_000, output.count < 3_000_000 else { return nil }
            let name = Data(("Examples/" + path).utf8)
            let bytes = Data(text.utf8)
            let size = little(UInt32(bytes.count))
            var crc = UInt32.max
            for byte in bytes {
                let offset = Int(UInt8(truncatingIfNeeded: crc) ^ byte)
                crc = crcTable[offset] ^ (crc >> 8)
            }
            var metadata = Data()
            for field in [20, 0x0800, 0, 0, 33] { metadata.append(contentsOf: short(field)) }
            metadata.append(contentsOf: little(~crc))
            metadata.append(contentsOf: size)
            metadata.append(contentsOf: size)
            metadata.append(contentsOf: short(name.count))
            metadata.append(contentsOf: short(0))
            index.append(contentsOf: little(0x02014b50))
            index.append(contentsOf: short(20))
            index.append(metadata)
            index.append(Data(repeating: 0, count: 10))
            index.append(contentsOf: little(UInt32(output.count)))
            index.append(name)
            output.append(contentsOf: little(0x04034b50))
            output.append(metadata)
            output.append(name)
            output.append(bytes)
        }
        let offset = little(UInt32(output.count))
        output.append(index)
        output.append(contentsOf: little(0x06054b50))
        output.append(contentsOf: little(0))
        output.append(contentsOf: short(files.count))
        output.append(contentsOf: short(files.count))
        output.append(contentsOf: little(UInt32(index.count)))
        output.append(contentsOf: offset)
        output.append(contentsOf: short(0))
        return output
    }
}
