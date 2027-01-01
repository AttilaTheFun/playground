import Foundation

/// Optional checkout-relative names for an outline. Regular files outside the
/// Swift index are included regardless of the manifest's resource declarations.
/// The inventory never opens a resource or interprets its contents.
public struct PackageInventory: Equatable, Sendable {
    public enum Omission: Equatable, Sendable {
        case tooLarge, ambiguousName
    }

    /// Bound the additional outline independently of the Swift index.
    public static let entryLimit = ProjectExport.entryLimit
    public private(set) var resourcePaths: Set<String> = []
    public private(set) var directories: Set<String> = []
    /// The sidebar can omit links and devices. Removing a file requires
    /// knowing that there are no skipped aliases or sources in this tree.
    fileprivate(set) var hasSpecialEntries = false
    /// On failure expose the Swift index alone. A partial listing would
    /// depend on enumeration order and could show full folders as empty.
    public private(set) var omission: Omission?

    fileprivate mutating func record(_ path: String, isDirectory: Bool) {
        guard omission == nil else { return }
        if directories.count + resourcePaths.count >= Self.entryLimit {
            self = Self(omission: .tooLarge)
        } else if directories.contains(path) || resourcePaths.contains(path) {
            self = Self(omission: .ambiguousName)
        } else if isDirectory {
            directories.insert(path)
        } else {
            resourcePaths.insert(path)
        }
    }

    fileprivate mutating func checkNames(against paths: Set<String>) {
        if !directories.isDisjoint(with: paths) || !resourcePaths.isDisjoint(with: paths) {
            self = Self(omission: .ambiguousName)
        }
    }
}

/// A selection of Swift source files. Reading an index does not run Package.swift,
/// consult Git configuration, resolve packages, or follow links into another checkout.
public struct SwiftPackageFolder: Sendable {
    public let directory: PackageDirectory
    public var root: URL { directory.url }
    private let searchParents: Bool
    public let paths: [String]
    /// Display only. Selection, editing and product membership use paths alone.
    public let inventory: PackageInventory?
    public let repository: URL?
    public let summary: PackageSummary?
    /// Retain the exact bytes for accepted manifests (at most 64 KiB).
    let manifestBytes: Data?
    public static let unsupportedManifest = "Shaker can’t read this manifest’s declarations. You can still browse and edit the files."
    private(set) var drafts: [String: ProjectFile] = [:]
    private var missing: Set<String> = []

    /// Keep removed files out of the disk index while their edits remain recoverable.
    public var missingDrafts: Set<String> {
        missing.filter { drafts[$0] != nil }
    }

    /// A pull may add, rename or delete sources. Replace the directory listing
    /// only on success. Drafts remain tied to their original paths and revisions.
    public func refreshed() throws -> Self {
        try refreshed(includingResources: inventory != nil)
    }

    public func refreshed(includingResources: Bool) throws -> Self {
        guard let next = try Self(opening: directory, searchParents: searchParents, includingResources: includingResources)
        else { throw ProjectError.unsafeFile }
        return try adoptingIndex(of: next)
    }

    /// A background scan may finish after the editor has parked or saved
    /// more files. Take only the listing from the scan, never its drafts.
    public func adoptingIndex(of scan: Self) throws -> Self {
        guard directory.identity == scan.directory.identity, searchParents == scan.searchParents,
              root.path.utf8.elementsEqual(scan.root.path.utf8) else { throw ProjectError.unsafeFile }
        var next = scan
        next.drafts = drafts
        next.missing = []
        guard !drafts.isEmpty else { return next }
        let members = Set(next.paths)
        for path in drafts.keys {
            try Task.checkCancellation()
            if let index = members.firstIndex(of: path) {
                guard members[index].utf8.elementsEqual(path.utf8) else { throw IndexError.ambiguousName }
            } else {
                next.missing.insert(path)
            }
        }
        return next
    }

    /// A product filter may only narrow the existing index. Keep the manifest
    /// accessible even for a product with no matching files on disk.
    public func paths(forProduct name: String) -> [String]? {
        guard let summary, summary.executableTargets[name] != nil || summary.libraries[name] != nil
        else { return nil }
        return ["Package.swift"] + summary.sourcePaths(for: name, in: paths)
    }

    public var unsavedCount: Int { drafts.count }

    public func hasDraft(_ path: String) -> Bool {
        drafts[path] != nil
    }

    /// Park a file returned by open(_:) or beginEditing(_:) with its exact
    /// base revision. A separately opened file lacks the checkout identity
    /// needed to associate it with a package, even at the same path.
    public mutating func storeDraft(_ file: ProjectFile, at path: String) throws {
        try requireMember(path, includingMissing: true)
        guard file.packageDirectory?.identity == directory.identity,
              file.file.path.utf8.elementsEqual(root.appendingPathComponent(path).path.utf8) else {
            throw ProjectError.unsafeFile
        }
        drafts[path] = file.hasUnsavedChanges ? file : nil
    }

    /// Transfer one draft to the active editor. Even if its path disappeared
    /// in a checkout, it must still open for recovery as a local copy.
    public mutating func beginEditing(_ path: String) throws -> ProjectFile {
        try requireMember(path, includingMissing: true)
        if let file = drafts.removeValue(forKey: path) { return file }
        return try open(path)
    }

    private func requireMember(_ path: String, includingMissing: Bool = false) throws {
        if includingMissing, let index = missing.firstIndex(of: path),
           missing[index].utf8.elementsEqual(path.utf8) { return }
        guard paths.contains(where: { $0.utf8.elementsEqual(path.utf8) }) else { throw ProjectError.unsafeFile }
    }

    public enum IndexError: Error, CustomStringConvertible {
        case tooManyFiles, tooDeep, ambiguousName
        public var description: String {
            switch self {
            case .tooManyFiles: "This package is too large to browse. Open a Swift file directly."
            case .tooDeep: "This package contains too many nested directories."
            case .ambiguousName: "Two paths in this package have equivalent Unicode names."
            }
        }
    }

    /// Only an explicitly selected directory grants access to its contents.
    /// Selecting one source file, even a manifest, does not grant sibling access.
    public init?(opening url: URL, includingResources: Bool = false) throws {
        try Task.checkCancellation()
        guard let directory = try PackageDirectory(opening: url) else { return nil }
        try self.init(opening: directory, searchParents: true, includingResources: includingResources)
    }

    /// A stored grant is specific to the package. Keep discovery of Git
    /// metadata inside that folder, including on later refreshes.
    public init?(opening directory: PackageDirectory, searchParents: Bool = false, includingResources: Bool = false) throws {
        try Task.checkCancellation()
        guard let entry = try directory.manifest() else { return nil }
        let manager = FileManager.default

        var pending: [(url: URL, prefix: String, depth: Int)] = [(directory.url, "", 0)]
        var names: Set<String> = []
        var inventory = includingResources ? PackageInventory() : nil
        var count = 0
        while let folder = pending.popLast() {
            try Task.checkCancellation()
            guard folder.depth <= 64 else { throw IndexError.tooDeep }
            guard folder.url.resolvingSymlinksInPath().path.utf8.elementsEqual(folder.url.path.utf8) else {
                throw ProjectError.unsafeFile
            }
            // Pull one level incrementally so a wide directory can't force an
            // unbounded array of URLs before the first limit or cancellation check.
            var failure: (any Error)?
            guard let children = manager.enumerator(
                at: folder.url, includingPropertiesForKeys: [],
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants],
                errorHandler: { _, error in
                    failure = error
                    return false
                }) else { throw ProjectError.unsafeFile }
            for case let child as URL in children {
                try Task.checkCancellation()
                count += 1
                guard count <= 50_000 else { throw IndexError.tooManyFiles }
                let name = child.lastPathComponent
                guard !name.hasPrefix(".") else { continue }
                let path = folder.prefix + name
                let attributes = try manager.attributesOfItem(atPath: child.path)
                switch attributes[.type] as? FileAttributeType {
                case .typeDirectory:
                    guard !name.hasPrefix("bazel-"), !["build", "DerivedData", "node_modules", "Pods", "Carthage"].contains(name) else { continue }
                    inventory?.record(path, isDirectory: true)
                    // Darwin may enumerate /var/... as /private/var/.... Keep
                    // the selected root spelling for the next link check.
                    let subfolder = folder.url.appendingPathComponent(name, isDirectory: true)
                    pending.append((subfolder, path + "/", folder.depth + 1))
                case .typeRegular where child.pathExtension.lowercased() == "swift":
                    guard names.insert(path).inserted else { throw IndexError.ambiguousName }
                case .typeRegular:
                    inventory?.record(path, isDirectory: false)
                default: inventory?.hasSpecialEntries = true
                }
            }
            if let failure { throw failure }
        }
        guard names.contains("Package.swift") else { throw ProjectError.unsafeFile }
        try Task.checkCancellation()
        inventory?.checkNames(against: names)
        self.directory = directory
        self.inventory = inventory
        self.searchParents = searchParents
        summary = PackageSummary(source: entry.original)
        manifestBytes = summary == nil ? nil : entry.original
        paths = ["Package.swift"] + names.filter { $0 != "Package.swift" }.sorted()
        repository = entry.repository(searchParents: searchParents)
        try Task.checkCancellation()
        try directory.check()
    }

    /// Recheck the path at selection time. A checkout can change under an open picker.
    public func open(_ path: String) throws -> ProjectFile {
        try requireMember(path)
        try directory.check()
        let url = root.appendingPathComponent(path)
        guard url.resolvingSymlinksInPath().path.utf8.elementsEqual(url.path.utf8),
            try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular
        else { throw ProjectError.unsafeFile }
        var file = try ProjectFile(opening: url)
        guard file.file.path.utf8.elementsEqual(url.path.utf8) else { throw ProjectError.unsafeFile }
        try directory.check()
        file.packageDirectory = directory
        return file
    }
}
