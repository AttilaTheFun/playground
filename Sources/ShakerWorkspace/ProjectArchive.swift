import Foundation

public enum ProjectArchive {
    /// Decode only our deterministic, stored ZIP format. Reencoding validates
    /// all names, flags, offsets, lengths, checksums and the central directory.
    public static func files(in archive: Data) throws -> [String: Data] {
        guard archive.count >= 22, archive.count <= 64 * 1024 * 1024 else { throw ProjectExportError.tooLarge }
        let bytes = [UInt8](archive)
        func short(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func word(_ i: Int) -> UInt32 { UInt32(short(i)) | UInt32(short(i + 2)) << 16 }
        var result: [String: Data] = [:]
        var i = 0
        while i <= bytes.count - 30, word(i) == 0x04034b50 {
            try Task.checkCancellation()
            let nameSize = short(i + 26)
            guard let size = Int(exactly: word(i + 18)) else { throw ProjectExportError.tooLarge }
            let next = i + 30 + nameSize
            guard nameSize > 0, nameSize <= 4096, result.count < ProjectExport.entryLimit,
                  short(i + 8) == 0, short(i + 28) == 0, next <= bytes.count,
                  size <= bytes.count - next,
                  let path = String(bytes: bytes[i + 30..<next], encoding: .utf8), result[path] == nil
            else { throw ProjectExportError.unsafePath }
            result[path] = Data(bytes[next..<(next + size)])
            i = next + size
        }
        guard result["Package.swift"] != nil, try ProjectExport.zip(result) == archive
        else { throw ProjectExportError.unsafePath }
        return result
    }
}
