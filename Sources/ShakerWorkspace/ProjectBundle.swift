import Foundation
#if canImport(Darwin)
import Darwin
#endif

extension ProjectTemplate {
    public func create(at url: URL) throws -> URL {
        let name = url.pathExtension.lowercased() == "shaker" ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
        return try ProjectBundle.create(at: url, files: files(named: name))
    }
}

/// A SwiftPM directory, optionally presented as a single document in Finder.
/// All files are staged beside the destination. A new document never replaces a folder.
public enum ProjectBundle {
    static func destination(_ destination: URL) throws -> (PackageDirectory, URL) {
        #if canImport(Darwin)
        // NSSavePanel returns /private/tmp or /private/var. Foundation's
        // canonical path omits /private on macOS. Only accept this exact
        // spelling change, keeping the check against redirected parents.
        let canonical = destination.deletingLastPathComponent().standardizedFileURL
            .appendingPathComponent(destination.lastPathComponent, isDirectory: true)
        let destination = (destination.isFileURL && destination.query == nil && destination.fragment == nil
            && (canonical.path.hasPrefix("/tmp/") || canonical.path.hasPrefix("/var/"))
            && destination.path.utf8.elementsEqual(("/private" + canonical.path).utf8))
            ? canonical : destination
        #endif
        let files = FileManager.default
        let name = destination.lastPathComponent
        let parent = destination.deletingLastPathComponent()
        guard destination.isFileURL, destination.query == nil, destination.fragment == nil,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf8.first != 46,
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              !name.utf8.contains(47), !name.utf8.contains(92), !name.utf8.contains(58),
              let directory = try PackageDirectory(opening: parent, matching: parent.path)
        else { throw ProjectError.unsafeFile }
        let target = directory.url.appendingPathComponent(name, isDirectory: true)
        guard destination.path.utf8.elementsEqual(target.path.utf8) else { throw ProjectError.unsafeFile }
        guard (try? files.attributesOfItem(atPath: target.path)) == nil else { throw CocoaError(.fileWriteFileExists) }

        return (directory, target)
    }

    static func stage(in directory: PackageDirectory, to target: URL,
                       populate: (PackageDirectory) throws -> Void) throws {
        let files = FileManager.default
        try directory.check()
        let staging = directory.url.appendingPathComponent(".shaker-new-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        guard let staged = try PackageDirectory(opening: staging, matching: staging.path) else { throw ProjectError.unsafeFile }
        var published = false
        defer {
            if !published, (try? staged.check()) != nil { try? files.removeItem(at: staging) }
        }
        try populate(staged)
        try directory.check()
        try staged.check()
        try Task.checkCancellation()
        #if canImport(Darwin)
        // A save panel's choice can become occupied during the copy, even
        // by an empty directory. Publish with a single exclusive rename.
        guard renamex_np(staging.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        #else
        try files.moveItem(at: staging, to: target)
        #endif
        published = true
    }

}
extension ProjectBundle {
    public static func files(in archive: Data) throws -> [String: Data] {
        try ProjectArchive.files(in: archive)
    }

    /// Called by the project templates and on first launch for the examples.
    public static func create(at url: URL, files: [String: Data]) throws -> URL {
        let (parent, target) = try destination(url)
        guard let manifest = files["Package.swift"], PackageSummary(source: manifest) != nil
        else { throw ProjectError.invalidText }
        try stage(in: parent, to: target) { staged in
            var seen = Set<String>()
            for path in files.keys.sorted() {
                try Task.checkCancellation()
                let parts = try ProjectExport.components(path)
                guard parts.allSatisfy({ !$0.hasPrefix(".") }), seen.insert(path.lowercased()).inserted,
                      let data = files[path] else { throw ProjectError.unsafeFile }
                let file = staged.url.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: .withoutOverwriting)
            }
            guard let folder = try SwiftPackageFolder(opening: staged, includingResources: true),
                  let inventory = folder.inventory, inventory.omission == nil,
                  Set(folder.paths).union(inventory.resourcePaths) == Set(files.keys)
            else { throw ProjectError.unsafeFile }
        }
        return target
    }

    /// The receipt lives outside the project. A removed or moved copy stays
    /// gone, and a later app update never rewrites an existing source file.
    public static func installOnce(in root: URL, restoring: Bool = false,
                                   archive: () throws -> Data) throws -> URL? {
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        guard let base = try PackageDirectory(opening: root) else { throw ProjectError.unsafeFile }
        let parentURL = base.url.appendingPathComponent("Projects", isDirectory: true)
        try base.check()
        try manager.createDirectory(at: parentURL, withIntermediateDirectories: true)
        guard let parent = try PackageDirectory(opening: parentURL, matching: parentURL.standardizedFileURL.path)
        else { throw ProjectError.unsafeFile }
        let receipt = parent.url.appendingPathComponent(".examples-installed")
        let copy = parent.url.appendingPathComponent("Examples", isDirectory: true)
        let installed = manager.fileExists(atPath: receipt.path)
        if manager.fileExists(atPath: copy.path) {
            guard let _ = try PackageDirectory(opening: copy, matching: copy.path) else { throw ProjectError.unsafeFile }
            guard installed else { throw CocoaError(.fileWriteFileExists) }
            return copy
        }
        guard !installed || restoring else { return nil }
        let entries = try files(in: archive())
        try parent.check()
        _ = try create(at: copy, files: entries)
        if !installed { try Data().write(to: receipt, options: .withoutOverwriting) }
        return copy
    }
}
