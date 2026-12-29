import Foundation
import ShakerScene

/// Each save writes a new document. A failed save cannot overwrite an
/// existing version. The file name is independent of user-supplied titles.
public struct Archive: Sendable {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }

    public func versions() throws -> [String] {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) { return [] }
        return try fm.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".shaker") }
            .sorted(by: >)
    }

    public func open(_ name: String) throws -> Document {
        guard name.hasSuffix(".shaker"), !name.contains("/"), !name.contains("\\"), !name.contains("\0")
        else { throw SceneError.invalidDocument }
        return try Document.read(Data(contentsOf: directory.appendingPathComponent(name)))
    }

    @discardableResult
    public func save(_ document: Document) throws -> String {
        let fm = FileManager.default
        let data = try document.encoded()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let ms = Int64(Date().timeIntervalSince1970 * 1000)
        let name = String(ms) + "-" + UUID().uuidString + ".shaker"
        let url = directory.appendingPathComponent(name)
        guard data.count <= 64 * 1024 * 1024 else { throw SceneError.budgetExceeded }
        // Publish only a complete document. Foundation's atomic writer can
        // replace an existing destination, so use a private staging name.
        let staging = directory.appendingPathComponent("." + UUID().uuidString + ".pending")
        defer { try? fm.removeItem(at: staging) }
        #if os(WASI)
            // The browser filesystem supports same-directory rename but
            // doesn't provide Foundation's atomic temporary-file writer.
            try data.write(to: staging)
        #else
            try data.write(to: staging, options: .atomic)
        #endif
        try fm.moveItem(at: staging, to: url)
        return name
    }
}
