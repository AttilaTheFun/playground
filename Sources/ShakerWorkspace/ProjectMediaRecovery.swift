import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A reversible move for an import published by this editor. The recovery
/// file stays inside the grant and outside the package's Resources and ZIP.
/// No user-selected import URL is retained. Neither direction overwrites.
public struct ProjectMediaRecovery: Sendable {
    public let receipt: ProjectMediaImport
    private let root: PackageDirectory
    private let original: FileHandle

    init(_ receipt: ProjectMediaImport, in root: PackageDirectory) throws {
        #if canImport(Darwin) || canImport(Glibc)
        self.receipt = receipt
        self.root = root
        // Retaining the file itself prevents a stale receipt from matching
        // a different file that later reuses the same name and inode.
        original = try Self.open(receipt.path, in: root)
        #else
        throw ProjectError.unsafeFile
        #endif
    }

    /// Run off the UI thread, after saving the reviewed source. Lock the
    /// same files as ProjectFile.save and revalidate against external writers.
    public func discard(in package: SwiftPackageFolder, source: String) throws -> SwiftPackageFolder {
        #if canImport(Darwin) || canImport(Glibc)
        guard package.directory.identity == root.identity, package.unsavedCount == 0,
              let inventory = package.inventory, inventory.omission == nil, !inventory.hasSpecialEntries,
              package.paths.count <= ProjectMediaImport.sourceLimit else { throw ProjectMediaImport.Issue.changed }
        var locks = [FileHandle]()
        defer { withExtendedLifetime(locks) {} }
        var sources = [String: Data]()
        var remaining = ProjectMediaImport.byteLimit
        for path in package.paths {
            let file = try Self.open(path, in: root)
            guard flock(file.fileDescriptor, LOCK_SH | LOCK_NB) == 0 else { throw ProjectError.busy }
            locks.append(file)
            let source = try ProjectExport.read(path, in: root, limit: remaining)
            remaining -= source.count
            sources[path] = source
        }
        let saved = try ProjectExport.read(receipt.path, in: root, limit: receipt.byteCount)
        try receipt.check(sources: sources, resources: inventory.resourcePaths, owner: source, saved: saved)
        let current = try package.refreshed()
        guard current.inventory == inventory, current.paths == package.paths else { throw ProjectMediaImport.Issue.changed }
        return try move(in: package, restoring: false) { updated in
            guard updated.paths == package.paths, updated.inventory?.omission == nil,
                  updated.inventory?.hasSpecialEntries == false,
                  updated.inventory?.directories == inventory.directories,
                  updated.inventory?.resourcePaths == inventory.resourcePaths.subtracting([receipt.path])
            else { throw ProjectMediaImport.Issue.changed }
            for (path, data) in sources {
                guard try ProjectExport.read(path, in: root, limit: data.count) == data
                else { throw ProjectMediaImport.Issue.changed }
            }
        }
        #else
        throw ProjectError.unsafeFile
        #endif
    }

    /// Restore even when unrelated files have changed. Undo must put back
    /// the original before publishing a recipe that references it.
    public func restore(in package: SwiftPackageFolder) throws -> SwiftPackageFolder {
        #if canImport(Darwin) || canImport(Glibc)
        guard package.directory.identity == root.identity else { throw ProjectError.conflict }
        return try move(in: package, restoring: true) { updated in
            guard updated.inventory?.resourcePaths.contains(receipt.path) == true
            else { throw ProjectMediaImport.Issue.changed }
        }
        #else
        throw ProjectError.unsafeFile
        #endif
    }

    #if canImport(Darwin) || canImport(Glibc)
    private static func open(_ path: String, in root: PackageDirectory) throws -> FileHandle {
        let parts = try ProjectExport.components(path)
        let parent = parts.count == 1 ? "." : parts.dropLast().joined(separator: "/")
        let directory = try ProjectPublication.openDirectory(parent, root: root)
        defer { close(directory) }
        guard let leaf = parts.last else { throw ProjectError.unsafeFile }
        let fd = openat(directory, leaf, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw ProjectError.unsafeFile }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_nlink == 1
        else { throw ProjectError.unsafeFile }
        return handle
    }

    private func move(in package: SwiftPackageFolder, restoring: Bool,
                      verify: (SwiftPackageFolder) throws -> Void) throws -> SwiftPackageFolder {
        let top = try root.duplicateDescriptor()
        defer { close(top) }
        let parent = String(receipt.path.dropLast(receipt.name.count + 1))
        let folder = try ProjectPublication.openDirectory(parent, root: root)
        defer { close(folder) }
        let live = (folder, receipt.name, receipt.path)
        let recovery = (top, receipt.recoveryName, receipt.recoveryName)
        let (from, to) = restoring ? (recovery, live) : (live, recovery)
        func matches(_ entry: (Int32, String, String)) -> Bool {
            var held = stat(), current = stat()
            return fstat(original.fileDescriptor, &held) == 0 &&
                fstatat(entry.0, entry.1, &current, AT_SYMLINK_NOFOLLOW) == 0 &&
                current.st_mode & 0o777 == 0o400 && current.st_nlink == 1 &&
                current.st_dev == held.st_dev && current.st_ino == held.st_ino
        }
        guard try ProjectExport.read(from.2, in: root, limit: receipt.byteCount) == receipt.bytes, matches(from)
        else { throw ProjectMediaImport.Issue.changed }
        try Task.checkCancellation()
        try Self.rename(from.0, from.1, to.0, to.1)
        do {
            let updated = try package.refreshed(includingResources: true)
            try verify(updated)
            guard try ProjectExport.read(to.2, in: root, limit: receipt.byteCount) == receipt.bytes, matches(to)
            else { throw ProjectMediaImport.Issue.changed }
            return updated
        } catch {
            if matches(to) { try Self.rename(to.0, to.1, from.0, from.1) }
            throw error
        }
    }

    private static func rename(_ source: Int32, _ from: String, _ destination: Int32, _ to: String) throws {
        #if canImport(Darwin)
        let result = renameatx_np(source, from, destination, to, UInt32(RENAME_EXCL))
        #else
        // Glibc's Swift module omits renameat2. Decline on old systems or
        // filesystems without RENAME_NOREPLACE rather than racing renameat.
        typealias Rename = @convention(c) (Int32, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>, UInt32) -> Int32
        guard let symbol = dlsym(nil, "renameat2") else { throw ProjectError.unsafeFile }
        let result = unsafeBitCast(symbol, to: Rename.self)(source, from, destination, to, 1)
        #endif
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
    #endif
}
