import Foundation

/// Native library entries live directly under the library root, one UUID per project.
public enum ProjectCopies {
    /// Publish the index last. If the app exits between writes, the next launch
    /// can still find the complete Swift file. A failed save can be retried.
    public static func save(_ source: Data, in root: URL, register: (String) throws -> Void) throws -> String {
        let files = FileManager.default
        let id = UUID().uuidString
        let folder = root.appendingPathComponent(id, isDirectory: true)
        let file = folder.appendingPathComponent("App.swift")
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            try source.write(to: file, options: .atomic)
            guard try Data(contentsOf: file) == source else { throw CocoaError(.fileWriteUnknown) }
            try register(id)
            return id
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    /// Ignore missing sources, unrelated folders, and links out of the library.
    public static func unindexed(in root: URL, excluding known: Set<String>) -> [String] {
        let files = FileManager.default
        guard let entries = try? files.contentsOfDirectory(atPath: root.path) else { return [] }
        func kind(_ url: URL) -> FileAttributeType? {
            (try? files.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
        }
        return entries.filter { id in
            guard !known.contains(id), UUID(uuidString: id) != nil else { return false }
            let folder = root.appendingPathComponent(id, isDirectory: true)
            return kind(folder) == .typeDirectory && kind(folder.appendingPathComponent("App.swift")) == .typeRegular
        }.sorted()
    }
}
