import Foundation
import ShakerMedia
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// An explicit import, freeze or flatten. The caller owns the subsequent undoable
/// source edit. A conflict or undo never deletes a published resource.
public struct ProjectMediaSave: Sendable {
    public let package: SwiftPackageFolder
    public let snapshot: ProjectMedia
    public let path: String
    public let source: String
    /// Keep this receipt only after the source edit succeeds. No subsequent
    /// save, flatten, undo or project opening ever discards files by itself.
    public let imported: ProjectMediaRecovery?

    /// The directory must already exist in a complete, granted inventory.
    /// This query does no I/O and does not create a file or grant permission.
    public static func destination(for sourcePath: String, in package: SwiftPackageFolder) -> String? {
        #if canImport(Darwin) || canImport(Glibc)
        guard let inventory = package.inventory, inventory.omission == nil,
              inventory.directories.count + inventory.resourcePaths.count < PackageInventory.entryLimit,
              package.paths.contains(where: { $0.utf8.elementsEqual(sourcePath.utf8) }),
              let parts = try? ProjectExport.components(sourcePath), let file = parts.last,
              file.hasSuffix(".swift"), file != "Package.swift", file != "Editor.swift" else { return nil }
        var candidates = [String]()
        if parts.count >= 3, parts[0] == "Sources" {
            let module = parts[1]
            candidates = ["Resources/" + module, "Sources/" + module + "/Resources"]
        }
        candidates.append("Resources")
        let declared = package.summary?.targets.values.filter { $0.contains(sourcePath) }.flatMap { target in
            target.resources.map { (target.path == "." ? "" : target.path + "/") + $0 }
        } ?? []
        let available = candidates.filter { path in
            guard let index = inventory.directories.firstIndex(of: path) else { return false }
            return inventory.directories[index].utf8.elementsEqual(path.utf8)
        }
        return available.first(where: declared.contains) ?? available.first
        #else
        return nil
        #endif
    }

    /// Run off the main actor. On return, recheck the current draft, selection
    /// and directory identity, adopt the index and commit `source` once.
    public init(_ action: MediaAssetAction, document: MediaDocument, sourcePath: String,
                in original: SwiftPackageFolder) throws {
        try Task.checkCancellation()
        guard let folder = Self.destination(for: sourcePath, in: original) else { throw MediaFailure.invalidResource }
        let baseline = try ProjectExport.read(sourcePath, in: original.directory, limit: 8 * 1024 * 1024)
        let previous = document.resourcePaths.isEmpty ? nil : try ProjectMedia(document, in: original)
        guard previous == nil || previous?.document == document else { throw ProjectError.conflict }

        let publication = try MediaPublication(action, document: document, folder: folder)
        guard let first = publication.files.first, let inventory = original.inventory,
              inventory.directories.count + inventory.resourcePaths.count + publication.files.count <= PackageInventory.entryLimit
        else { throw MediaFailure.limit }
        path = first.path
        let proposed = try publication.document.swiftSource()
        guard proposed.utf8.count <= 8 * 1024 * 1024 else { throw MediaFailure.limit }
        try previous?.check(in: original)
        for file in publication.files {
            try Task.checkCancellation()
            let leaf = String(file.path.dropFirst(folder.count + 1))
            guard file.path == folder + "/" + leaf, !leaf.contains("/") else { throw MediaFailure.invalidResource }
            try ProjectPublication.publish(file.bytes, named: leaf, in: folder, root: original.directory, readOnly: true)
        }
        package = try original.refreshed(includingResources: true)
        for file in publication.files {
            guard try ProjectExport.read(file.path, in: package.directory, limit: MediaDocument.resourceByteLimit) == file.bytes
            else { throw ProjectError.conflict }
        }
        guard try ProjectExport.read(sourcePath, in: package.directory, limit: 8 * 1024 * 1024) == baseline
        else { throw ProjectError.conflict }
        let parsed = try MediaDocument(swiftSource: proposed)
        snapshot = try ProjectMedia(parsed, in: package)
        try previous?.check(in: package)
        try Task.checkCancellation()
        source = proposed
        if let receipt = ProjectMediaImport(publication, action: action, sourcePath: sourcePath) {
            imported = try? ProjectMediaRecovery(receipt, in: original.directory)
        } else {
            imported = nil
        }
    }
}

/// Publish a new package member relative to a retained directory grant.
/// Editable sources and immutable media use the same no-replacement operation.
enum ProjectPublication {
    #if canImport(Darwin) || canImport(Glibc)
    static func openDirectory(_ path: String, root: PackageDirectory) throws -> Int32 {
        let parts = path == "." ? [] : try ProjectExport.components(path)
        var fd = try root.duplicateDescriptor()
        for name in parts {
            let next = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_DIRECTORY | O_NONBLOCK)
            close(fd)
            guard next >= 0 else { throw ProjectError.unsafeFile }
            fd = next
        }
        return fd
    }

    /// Stage privately in the target folder. A hard-link publication is
    /// atomic and refuses every existing destination, including a symlink.
    static func publish(_ bytes: Data, named leaf: String, in folder: String, root: PackageDirectory, readOnly: Bool) throws {
        guard !leaf.hasPrefix("."), try ProjectExport.components(leaf).count == 1 else { throw ProjectError.unsafeFile }
        let directory = try openDirectory(folder, root: root)
        defer { close(directory) }
        let temporary = ".shaker-" + UUID().uuidString
        let fd = openat(directory, temporary, O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW | O_WRONLY, 0o600)
        guard fd >= 0 else { throw ProjectError.unsafeFile }
        defer { close(fd) }
        func sameFile(_ name: String) -> Bool {
            var opened = stat(), current = stat()
            return fstat(fd, &opened) == 0 &&
                fstatat(directory, name, &current, AT_SYMLINK_NOFOLLOW) == 0 &&
                current.st_dev == opened.st_dev && current.st_ino == opened.st_ino
        }
        var staged = true
        defer {
            if staged, sameFile(temporary) { unlinkat(directory, temporary, 0) }
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        try file.write(contentsOf: bytes)
        guard fchmod(fd, readOnly ? 0o400 : 0o600) == 0 else { throw ProjectError.unsafeFile }
        try file.synchronize()
        try Task.checkCancellation()
        let checked = try openDirectory(folder, root: root)
        defer { close(checked) }
        var before = stat(), current = stat(), asset = stat()
        guard fstat(directory, &before) == 0, fstat(checked, &current) == 0,
              before.st_dev == current.st_dev, before.st_ino == current.st_ino,
              fstat(fd, &asset) == 0, asset.st_size == bytes.count, asset.st_nlink == 1,
              sameFile(temporary) else { throw ProjectError.conflict }
        guard linkat(directory, temporary, directory, leaf, 0) == 0 else { throw ProjectError.unsafeFile }
        guard sameFile(leaf), sameFile(temporary), unlinkat(directory, temporary, 0) == 0
        else { throw ProjectError.conflict }
        staged = false
        try root.check()
    }
    #else
    static func publish(_ bytes: Data, named leaf: String, in folder: String, root: PackageDirectory, readOnly: Bool) throws {
        throw MediaFailure.invalidResource
    }
    #endif
}
