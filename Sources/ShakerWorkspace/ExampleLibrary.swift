import Foundation

/// The enclosing directory records first launch even after the project
/// is deleted. Never refresh an installed project from the bundle.
public enum ExampleLibrary {
    private static func container(_ root: URL) -> URL {
        root.appendingPathComponent("BundledProjects", isDirectory: true)
    }

    private static func marker(_ directory: URL) -> URL {
        directory.appendingPathComponent(".shaker-examples")
    }

    private static func existing(in root: URL) throws -> URL? {
        let files = FileManager.default
        let parent = container(root)
        let package = parent.appendingPathComponent("Examples", isDirectory: true)
        for directory in [parent, package] {
            do {
                guard try files.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory
                else { throw ProjectError.unsafeFile }
            } catch CocoaError.fileReadNoSuchFile { return nil }
            catch CocoaError.fileNoSuchFile { return nil }
            // A coincidental folder name must never authorize deletion.
            if directory == parent {
                guard try files.attributesOfItem(atPath: marker(parent).path)[.type] as? FileAttributeType == .typeRegular
                else { throw ProjectError.unsafeFile }
            }
        }
        return package
    }

    public static func install(in root: URL, sources: () -> [String: String]) throws -> URL? {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let parent = container(root)
        if files.fileExists(atPath: parent.path) { return try existing(in: root) }

        let staging = root.appendingPathComponent(".seed-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let package = staging.appendingPathComponent("Examples", isDirectory: true)
        let entries = sources()
        guard entries["Package.swift"] != nil else { throw ProjectError.unsafeFile }
        for (path, source) in entries {
            guard path.hasSuffix(".swift"), !path.utf8.contains(0),
                  path.split(separator: "/", omittingEmptySubsequences: false)
                    .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
            else { throw ProjectError.unsafeFile }
            let file = package.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(source.utf8).write(to: file, options: .withoutOverwriting)
        }
        try Data().write(to: marker(staging), options: .withoutOverwriting)
        try files.moveItem(at: staging, to: parent)
        return try existing(in: root)
    }

    public static func delete(in root: URL) throws {
        if let package = try existing(in: root) {
            try FileManager.default.removeItem(at: package)
        }
    }
}
