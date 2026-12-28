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
        try data.write(to: url)
        return name
    }
}
