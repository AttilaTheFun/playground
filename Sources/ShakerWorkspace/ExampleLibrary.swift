import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// The enclosing directory records first launch even after the project
/// is deleted. Never refresh an installed project from the bundle.
public enum ExampleLibrary {
    private static let seed = PackageSeed(
        parentName: "BundledProjects", name: "Examples", markerName: ".shaker-examples",
        markerData: Data(), hiddenData: nil, notices: [],
        legacyPaths: ["Slalom/Main.swift", "Slalom/Sources/Slalom/SlalomApp.swift",
                      "Slalom/Sources/SlalomGame/SlalomScene.swift",
                      "ReadingRoom/Sources/ReadingRoom/main.swift", "ReadingRoom/Sources/ReadingRoom/Scene.swift"])

    public static func install(in root: URL, sources: () -> [String: String]) throws -> URL? {
        try seed.install(in: root, sources: sources).package
    }

    /// A prior, independently editable checkout. Never a fallback after removal.
    public static func previous(in root: URL) throws -> URL? {
        try seed.previous(in: root)
    }

    /// An explicit user request can undo deletion or obtain a fresh sibling
    /// of a customized older layout. Never overwrite an existing directory.
    public static func restore(in root: URL, sources: () -> [String: String]) throws -> URL {
        guard let package = try seed.install(in: root, restoring: true, sources: sources).package
        else { throw ProjectError.missing }
        return package
    }

    /// Install a template in a new, unoccupied directory. The caller
    /// supplies only a built-in catalog of Swift files and a manifest.
    public static func create(_ sources: [String: String], at destination: URL) throws -> URL {
        try seed.publish(to: destination) { sources }
    }

    public static func delete(in root: URL) throws {
        if let package = try seed.active(in: root)?.package {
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
    public static let shakerVersion = "0.74.1"
    /// Existing editable checkouts retain the release or revision they shipped with.
    static let previousVersion = "0.73.1"
    public static let shakerRevision = "4f8403eebced871b3919f4ec0d73782e9b699c97"

    /// Compatibility is for opening existing projects only. New packages
    /// and signed release verification always use shakerVersion exactly.
    public static func usesBundledShaker(_ summary: PackageSummary) -> Bool {
        guard summary.dependencies.count == 1, let shaker = summary.dependencies.first else { return false }
        return shaker.matches(url: shakerURL, exact: shakerVersion)
            || shaker.matches(url: shakerURL, exact: previousVersion)
            || shaker.matches(url: shakerURL, revision: shakerRevision)
    }

    public var url: URL? {
        if case let .available(url) = self { return url }
        return nil
    }

    private static let hidden = Data("removed\n".utf8)
    private static let seed = PackageSeed(
        parentName: "BundledOrbit", name: "Orbit", markerName: ".shaker-orbit",
        markerData: Data("visible\n".utf8), hiddenData: hidden, notices: ["LICENSE", "OrbitCredits.txt"],
        legacyPaths: ["Shaker/Package.swift", "Shaker/Sources/ShakerWorld/World.swift"])

    /// Read the resource only on first install, before publishing the package.
    /// If the folder was moved or deleted in Finder, never recreate it.
    public static func install(in root: URL, catalog: () throws -> Data) throws -> Self {
        let installed = try seed.install(in: root) { try bundledFiles(catalog()) }
        guard let package = installed.package else { return .missing }
        return installed.hidden ? .removed : .available(package)
    }

    public static func previous(in root: URL) throws -> URL? {
        try seed.previous(in: root)
    }

    /// Reopen a hidden checkout with its edits intact. Only a deleted
    /// project or a pre-0.73 install requires a fresh copy of the catalog.
    public static func restore(in root: URL, catalog: () throws -> Data) throws -> Self {
        let installed = try seed.install(in: root, restoring: true) { try bundledFiles(catalog()) }
        guard let package = installed.package else { throw ProjectError.missing }
        return installed.hidden ? try setRemoved(false, in: root) : .available(package)
    }

    /// Parse the same catalog for installation and comparison with an editable checkout.
    public static func bundledFiles(_ data: Data) throws -> [String: String] {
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
        try seed.publish(to: destination) { try bundledFiles(catalog()) }
    }

    /// The opt-out belongs to Shaker, outside the editable SwiftPM project.
    /// Use restore(in:catalog:) to also handle a deletion or a legacy layout.
    public static func setRemoved(_ removed: Bool, in root: URL) throws -> Self {
        guard let installed = try seed.active(in: root), let package = installed.package
        else { throw ProjectError.missing }
        if installed.hidden != removed {
            let data = removed ? hidden : seed.markerData
            try data.write(to: seed.marker(installed.parent), options: .atomic)
        }
        return removed ? .removed : .available(package)
    }
}

private struct PackageSeed: Sendable {
    let parentName: String
    let name: String
    let markerName: String
    let markerData: Data
    let hiddenData: Data?
    let notices: Set<String>
    let legacyPaths: [String]

    struct Installation: Equatable {
        let parent: URL
        let package: URL?
        let hidden: Bool
        let current: Bool
    }

    func container(_ root: URL, upgraded: Bool = false) -> URL {
        root.appendingPathComponent(upgraded ? parentName + "-073" : parentName, isDirectory: true)
    }

    func marker(_ directory: URL) -> URL {
        directory.appendingPathComponent(markerName)
    }

    /// Keep the original visibility marker readable on rollback. The format
    /// belongs to the installation, outside the user's editable package.
    private func format(_ parent: URL) -> URL {
        parent.appendingPathComponent(".shaker-layout-073")
    }

    private func exists(_ item: URL, as type: FileAttributeType) throws -> Bool {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: item.path)
            guard attributes[.type] as? FileAttributeType == type else { throw ProjectError.unsafeFile }
            return true
        } catch CocoaError.fileReadNoSuchFile { return false }
        catch CocoaError.fileNoSuchFile { return false }
    }

    private func installation(in root: URL, upgraded: Bool = false) throws -> Installation? {
        guard root.isFileURL else { throw ProjectError.unsafeFile }
        let parent = container(root, upgraded: upgraded)
        guard try exists(parent, as: .typeDirectory) else { return nil }
        let current = try exists(format(parent), as: .typeRegular)
        let token = marker(parent)
        guard (!upgraded || current), try exists(token, as: .typeRegular),
              let size = try FileManager.default.attributesOfItem(atPath: token.path)[.size] as? NSNumber,
              size.intValue == markerData.count || size.intValue == hiddenData?.count
        else { throw ProjectError.unsafeFile }
        let data = try Data(contentsOf: token)
        guard data == markerData || data == hiddenData else { throw ProjectError.unsafeFile }
        let package = parent.appendingPathComponent(name, isDirectory: true)
        return Installation(parent: parent, package: try exists(package, as: .typeDirectory) ? package : nil,
                            hidden: data == hiddenData, current: current)
    }

    /// Once a sibling has been published its own opt-out is authoritative.
    func active(in root: URL) throws -> Installation? {
        try installation(in: root, upgraded: true) ?? installation(in: root)
    }

    func previous(in root: URL) throws -> URL? {
        guard let active = try installation(in: root, upgraded: true),
              active.package != nil, !active.hidden else { return nil }
        return try installation(in: root)?.package
    }

    /// Recognize the old file layout even if Package.swift has been edited.
    /// Inspect a few known paths component by component, without following links.
    private func legacy(_ package: URL) throws -> Bool {
        lookup: for path in legacyPaths {
            var url = package
            var parts = path.split(separator: "/")
            let filename = parts.removeLast()
            for component in parts {
                url.appendPathComponent(String(component), isDirectory: true)
                guard try exists(url, as: .typeDirectory) else { continue lookup }
            }
            if try exists(url.appendingPathComponent(String(filename)), as: .typeRegular) { return true }
        }
        return false
    }

    func install(in root: URL, restoring: Bool = false,
                 sources: () throws -> [String: String]) throws -> Installation {
        let files = FileManager.default
        let existing = try active(in: root)
        if let existing {
            if existing.current {
                guard restoring, existing.package == nil else { return existing }
                let target = existing.parent.resolvingSymlinksInPath().appendingPathComponent(name, isDirectory: true)
                _ = try publish(to: target, entries: sources)
                guard let restored = try active(in: root) else { throw ProjectError.missing }
                return restored
            }
            if !restoring {
                guard !existing.hidden, let package = existing.package, try legacy(package) else { return existing }
            }
        }

        try files.createDirectory(at: root, withIntermediateDirectories: true)
        guard let directory = try PackageDirectory(opening: root) else { throw ProjectError.unsafeFile }
        let parent = container(directory.url, upgraded: existing != nil)
        let entries = try sources()
        try stage(in: directory, to: parent) { staged in
            try write(entries, to: staged.url.appendingPathComponent(name, isDirectory: true))
            try markerData.write(to: marker(staged.url), options: .withoutOverwriting)
            try Data().write(to: format(staged.url), options: .withoutOverwriting)
            // A move or an opt-out during staging is a new user decision.
            guard try active(in: root) == existing else { throw ProjectError.conflict }
        }
        guard let installed = try active(in: root) else { throw ProjectError.missing }
        return installed
    }

    func publish(to destination: URL, entries load: () throws -> [String: String]) throws -> URL {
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

        let entries = try load()
        try stage(in: directory, to: target) { staged in
            try write(entries, to: staged.url)
            guard let index = try SwiftPackageFolder(opening: staged, includingResources: true),
                  index.inventory?.resourcePaths == notices,
                  Set(index.paths).union(notices) == Set(entries.keys)
            else { throw ProjectError.unsafeFile }
        }
        return target
    }

    private func stage(in directory: PackageDirectory, to target: URL,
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
