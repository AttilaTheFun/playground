import Foundation

public enum ProjectExportError: Error, LocalizedError, Sendable {
    case unsafePath, tooLarge, empty, incompleteWebsite, changed, invalidAudio, unsupportedApp, privateMaterial(String)
    case unsupportedWebSource, requiresShakerScene

    public var errorDescription: String? {
        switch self {
        case .unsafePath: "Choose regular files with distinct names inside the selected folder."
        case .tooLarge: "Choose a smaller export. ZIP files can include up to 10,000 files and 256 MiB of data."
        case .empty: "There are no files to export."
        case .incompleteWebsite: "Choose a built website folder containing index.html and its assets."
        case .changed: "The project changed during export. Review the saved files and try again."
        case .invalidAudio: "Choose a nonempty stereo recording with a supported sample rate."
        case .unsupportedApp: "Direct builds require a SwiftUI app up to 1 MiB with supported system imports and no plug-ins or macros. Open the sources in Xcode for other builds."
        case .unsupportedWebSource: "Remove custom macros and local file directives or choose an already built website folder."
        case .requiresShakerScene: "This app uses ShakerScene. Export the Swift package and build it in Xcode or with SwiftPM."
        case .privateMaterial(let name): "Review \(name) for local paths, credentials or signing material before exporting."
        }
    }
}

public enum ProjectExport {
    static let entryLimit = 10_000
    static let limit = 256 * 1_024 * 1_024

    static func components(_ name: String) throws -> [String] {
        let parts = name.components(separatedBy: "/")
        guard !name.isEmpty, name.utf8.count <= 4_096, parts.count <= 65,
              !name.contains("\\"), !name.contains(":"), !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasSuffix(" ") && !$0.hasSuffix(".") })
        else { throw ProjectExportError.unsafePath }
        return parts
    }

    /// Stored ZIP entries work for source, native project templates and
    /// already compressed assets. No shell, manifest or archive utility runs.
    public static func zip(_ files: [String: Data], executables: Set<String> = []) throws -> Data {
        guard executables.isSubset(of: files.keys) else { throw ProjectExportError.unsafePath }
        return try archive(paths: Array(files.keys), executables: executables) { name, _ in
            guard let data = files[name] else { throw ProjectExportError.changed }
            return data
        }
    }

    static func archive(paths: [String], executables: Set<String> = [],
                        load: (String, Int) throws -> Data) throws -> Data {
        guard !paths.isEmpty else { throw ProjectExportError.empty }
        guard paths.count <= entryLimit else { throw ProjectExportError.tooLarge }
        var written = Set<String>()
        var zip = Data(), central = Data()
        var available = limit
        for path in paths.sorted() {
            try Task.checkCancellation()
            let parts = try components(path)
            // Reject file/directory aliases even on case-insensitive volumes.
            var prefix = ""
            for part in parts.dropLast() {
                prefix += part.lowercased()
                guard !written.contains(prefix) else { throw ProjectExportError.unsafePath }
                prefix += "/"
                written.insert(prefix)
            }
            let folded = path.lowercased()
            guard !written.contains(folded + "/"), written.insert(folded).inserted else {
                throw ProjectExportError.unsafePath
            }
            let bytes = try load(path, available)
            guard bytes.count <= available else { throw ProjectExportError.tooLarge }
            try checkForPrivateMaterial(bytes, name: path)
            available -= bytes.count
            let name = Data(path.utf8)
            let offset = UInt32(zip.count)
            var record = Data()
            record.short(20)       // Minimum reader version
            record.short(0x0800)   // UTF-8
            record.short(0)        // Store
            record.short(0)
            record.short(33)       // Fixed DOS date, 1 January 1980
            record.word(try checksum(bytes))
            record.word(UInt32(bytes.count))
            record.word(UInt32(bytes.count))
            record.short(UInt16(name.count))
            record.short(0)
            zip.word(0x04034b50)
            zip.append(record)
            zip.append(name)
            zip.append(bytes)
            central.word(0x02014b50)
            central.short(0x0314) // Unix, version 2.0
            central.append(record)
            central.short(0)
            central.short(0)
            central.short(0)
            central.word(UInt32(executables.contains(path) ? 0o100755 : 0o100644) << 16)
            central.word(offset)
            central.append(name)
        }
        let start = UInt32(zip.count)
        zip.append(central)
        zip.word(0x06054b50)
        zip.short(0)
        zip.short(0)
        zip.short(UInt16(paths.count))
        zip.short(UInt16(paths.count))
        zip.word(UInt32(central.count))
        zip.word(start)
        zip.short(0)
        return zip
    }

    private static let table: [UInt32] = (0..<256).map { byte in
        var word = UInt32(byte)
        for _ in 0..<8 { word = word & 1 == 0 ? word >> 1 : (word >> 1) ^ 0xedb88320 }
        return word
    }

    private static func checksum(_ data: Data) throws -> UInt32 {
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var value = UInt32.max
            for start in stride(from: 0, to: bytes.count, by: 65_536) {
                try Task.checkCancellation()
                for i in start..<min(start + 65_536, bytes.count) {
                    value = table[Int(UInt8(truncatingIfNeeded: value) ^ bytes[i])] ^ (value >> 8)
                }
            }
            return ~value
        }
    }

    /// PCM with alternating left and right 16-bit samples.
    public static func wave(stereo samples: [Int16], sampleRate: Int) throws -> Data {
        guard (1...384_000).contains(sampleRate), !samples.isEmpty, samples.count.isMultiple(of: 2),
              samples.count <= limit / 2 else { throw ProjectExportError.invalidAudio }
        let size = UInt32(samples.count * 2)
        var audio = Data(capacity: 44 + Int(size))
        audio.append(contentsOf: "RIFF".utf8)
        audio.word(36 + size)
        audio.append(contentsOf: "WAVEfmt ".utf8)
        audio.word(16)
        audio.short(1)
        audio.short(2)
        audio.word(UInt32(sampleRate))
        audio.word(UInt32(sampleRate * 4))
        audio.short(4)
        audio.short(16)
        audio.append(contentsOf: "data".utf8)
        audio.word(size)
        #if _endian(little)
        samples.withUnsafeBytes { audio.append(contentsOf: $0) }
        #else
        for sample in samples { audio.short(UInt16(bitPattern: sample)) }
        #endif
        return audio
    }
}

private extension Data {
    mutating func short(_ value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func word(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
