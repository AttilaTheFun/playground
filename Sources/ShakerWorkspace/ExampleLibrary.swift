import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// The enclosing directory records first launch even after the project
/// is deleted. Never refresh an installed project from the bundle.
public enum ExampleLibrary {
    private static let seed = PackageSeed(parentName: "BundledProjects", name: "Examples",
                                          markerName: ".shaker-examples", markerData: Data(), notices: [])

    public static func install(in root: URL, sources: () -> [String: String]) throws -> URL? {
        try seed.install(in: root, sources: sources)
    }

    public static func delete(in root: URL) throws {
        if let package = try seed.existing(in: root) {
            try FileManager.default.removeItem(at: package)
        }
    }
}

/// Orbit ships separately so an upgrade can offer it without touching the
/// user's existing Examples package or any other project named Orbit.
public enum OrbitExample: Equatable, Sendable {
    case available(URL)
    case removed
    case missing

    /// The two example generators and the editor must agree on the exact
    /// package built into this version of Shaker.
    public static let shakerURL = "https://github.com/AttilaTheFun/shaker.git"
    public static let shakerRevision = "4f8403eebced871b3919f4ec0d73782e9b699c97"

    /// Only the exact unaliased pin can use the built-in dependency offline.
    /// Matching the package identity or an abbreviated revision is insufficient.
    public static func usesBundledShaker(_ summary: PackageSummary) -> Bool {
        summary.dependencies.count == 1
            && summary.dependencies[0].matches(url: shakerURL, revision: shakerRevision)
    }

    public var url: URL? {
        if case let .available(url) = self { return url }
        return nil
    }

    private static let seed = PackageSeed(parentName: "BundledOrbit", name: "Orbit",
                                          markerName: ".shaker-orbit", markerData: Data("visible\n".utf8),
                                          notices: ["LICENSE", "OrbitCredits.txt"])
    private static let hidden = Data("removed\n".utf8)

    /// Read the resource only on first install, before publishing the package.
    /// If the folder was moved or deleted in Finder, never recreate it.
    public static func install(in root: URL, catalog: () throws -> Data) throws -> Self {
        let package = try seed.install(in: root) { try bundledFiles(catalog()) }
        guard let package else { return .missing }
        return try state(of: package, in: root)
    }

    private static func bundledFiles(_ data: Data) throws -> [String: String] {
        guard data.count < 2_000_000 else { throw ProjectError.oversized }
        let files = try JSONDecoder().decode([String: String].self, from: data)
        let required = seed.notices.union(["Package.swift", "Orbit/OrbitApp.swift",
                                          "Orbit/Abilities/Gravity.swift"])
        guard required.allSatisfy({ files[$0]?.isEmpty == false }),
              files.keys.allSatisfy({ $0.hasPrefix("Orbit/") || required.contains($0) }),
              Set(files.keys.map { $0.lowercased() }).count == files.count
        else { throw ProjectError.unsafeFile }
        return files
    }

    /// Export only on an explicit save to a new folder. The caller holds
    /// access to its parent. No library entry or installation marker is used.
    public static func saveFreshCopy(to destination: URL, catalog: () throws -> Data) throws -> URL {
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

        let entries = try bundledFiles(catalog())
        try directory.check()
        let staging = directory.url.appendingPathComponent(".orbit-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        guard let staged = try PackageDirectory(opening: staging, matching: staging.path) else { throw ProjectError.unsafeFile }
        var published = false
        defer {
            if !published, (try? staged.check()) != nil { try? files.removeItem(at: staging) }
        }
        try seed.write(entries, to: staging)
        guard let index = try SwiftPackageFolder(opening: staged, includingResources: true),
              index.inventory?.resourcePaths == seed.notices,
              Set(index.paths).union(seed.notices) == Set(entries.keys)
        else { throw ProjectError.unsafeFile }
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
        return target
    }

    /// The opt-out belongs to Shaker, outside the editable SwiftPM project.
    /// Restore reopens exactly the same directory, even across app upgrades.
    public static func setRemoved(_ removed: Bool, in root: URL) throws -> Self {
        guard let package = try seed.existing(in: root) else { throw ProjectError.missing }
        let next: Self = removed ? .removed : .available(package)
        if try state(of: package, in: root) != next {
            let data = removed ? hidden : seed.markerData
            try data.write(to: seed.marker(seed.container(root)), options: .atomic)
        }
        return next
    }

    private static func state(of package: URL, in root: URL) throws -> Self {
        let data = try Data(contentsOf: seed.marker(seed.container(root)))
        if data == seed.markerData { return .available(package) }
        if data == hidden { return .removed }
        throw ProjectError.unsafeFile
    }
}

private struct PackageSeed: Sendable {
    let parentName: String
    let name: String
    let markerName: String
    let markerData: Data
    let notices: Set<String>

    func container(_ root: URL) -> URL {
        root.appendingPathComponent(parentName, isDirectory: true)
    }

    func marker(_ directory: URL) -> URL {
        directory.appendingPathComponent(markerName)
    }

    func existing(in root: URL) throws -> URL? {
        let files = FileManager.default
        let parent = container(root)
        let package = parent.appendingPathComponent(name, isDirectory: true)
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

    func install(in root: URL, sources: () throws -> [String: String]) throws -> URL? {
        let files = FileManager.default
        guard root.isFileURL else { throw ProjectError.unsafeFile }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let parent = container(root)
        if files.fileExists(atPath: parent.path) { return try existing(in: root) }

        let staging = root.appendingPathComponent(".seed-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let package = staging.appendingPathComponent(name, isDirectory: true)
        try write(sources(), to: package)
        try markerData.write(to: marker(staging), options: .withoutOverwriting)
        try files.moveItem(at: staging, to: parent)
        return try existing(in: root)
    }

    func write(_ entries: [String: String], to package: URL) throws {
        let files = FileManager.default
        guard entries["Package.swift"] != nil else { throw ProjectError.unsafeFile }
        for (path, source) in entries {
            try Task.checkCancellation()
            // Split filesystem bytes even if a combining character makes a
            // slash part of a longer Swift Character.
            let components = path.utf8.split(separator: 47, omittingEmptySubsequences: false)
            guard path.hasSuffix(".swift") || notices.contains(path),
                  path.rangeOfCharacter(from: .controlCharacters) == nil,
                  !path.utf8.contains(92), !path.utf8.contains(58),
                  components.allSatisfy({ !$0.isEmpty && $0.first != 46 })
            else { throw ProjectError.unsafeFile }
            let file = package.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(source.utf8).write(to: file, options: .withoutOverwriting)
        }
    }
}
