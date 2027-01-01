import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The host obtains access before opening the selected folder.
public struct PackageDirectory: Sendable {
    public let url: URL
    /// Compare live checkouts only. A device and inode may be reused once the
    /// last handle closes. The project library separately checks birth time.
    public let identity: String
    #if canImport(Darwin) || canImport(Glibc)
    // Keep the inode alive while an index or a draft refers to the folder.
    private let handle: FileHandle
    #endif

    /// An explicit choice can be an alias. When restoring an existing
    /// reference, check the resolved spelling before opening the directory.
    public init?(opening selection: URL, matching path: String? = nil) throws {
        guard selection.isFileURL, selection.user == nil, selection.password == nil,
              selection.port == nil, selection.query == nil, selection.fragment == nil,
              ["", "localhost"].contains(selection.host?.lowercased() ?? ""),
              !selection.path.isEmpty, !selection.path.utf8.contains(0) else { throw ProjectError.unsafeFile }
        let directory = selection.standardizedFileURL.resolvingSymlinksInPath()
        if let path, !directory.path.utf8.elementsEqual(path.utf8) { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        url = directory
        #if canImport(Darwin) || canImport(Glibc)
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw ProjectError.unsafeFile }
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw ProjectError.unsafeFile }
        identity = Self.identifier(info)
        #else
        identity = try Self.identifier(directory)
        #endif
        try check()
    }

    #if canImport(Darwin) || canImport(Glibc)
    /// Begin descriptor-relative writes at the inode retained by the grant.
    /// The caller owns the duplicate and must close it.
    func duplicateDescriptor() throws -> Int32 {
        try check()
        let fd = fcntl(handle.fileDescriptor, F_DUPFD_CLOEXEC, 0)
        guard fd >= 0 else { throw ProjectError.unsafeFile }
        return fd
    }

    private static func identifier(_ info: stat) -> String {
        #if canImport(Darwin)
        return "\(info.st_dev):\(info.st_ino):\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec)"
        #else
        return "\(info.st_dev):\(info.st_ino)"
        #endif
    }
    #else
    private static func identifier(_ directory: URL) throws -> String {
        let info = try FileManager.default.attributesOfItem(atPath: directory.path)
        guard info[.type] as? FileAttributeType == .typeDirectory,
              let device = info[.systemNumber] as? NSNumber, let inode = info[.systemFileNumber] as? NSNumber
        else { throw ProjectError.unsafeFile }
        return "\(device):\(inode)"
    }
    #endif

    public func check() throws {
        guard url.resolvingSymlinksInPath().path.utf8.elementsEqual(url.path.utf8)
        else { throw ProjectError.unsafeFile }
        #if canImport(Darwin) || canImport(Glibc)
        try withExtendedLifetime(handle) {
            var info = stat()
            guard lstat(url.path, &info) == 0, Self.identifier(info) == identity else { throw ProjectError.conflict }
        }
        #else
        guard try Self.identifier(url) == identity else { throw ProjectError.conflict }
        #endif
    }

    /// A displayed resource can move after indexing. Check the path again
    /// before handing it to the system's file browser. Never open its data.
    public func location(ofResource item: ProjectTreeItem) throws -> URL {
        guard item.isResource, item.children == nil else { throw ProjectError.unsafeFile }
        try check()
        let candidate = url.appendingPathComponent(item.path, isDirectory: false)
        let resolved = candidate.standardizedFileURL.resolvingSymlinksInPath()
        guard resolved.path.utf8.elementsEqual(candidate.path.utf8),
              candidate.path.utf8.starts(with: (url.path == "/" ? "/" : url.path + "/").utf8),
              try FileManager.default.attributesOfItem(atPath: candidate.path)[.type] as? FileAttributeType == .typeRegular
        else { throw ProjectError.unsafeFile }
        try check()
        return candidate
    }

    /// Read only the regular UTF-8 manifest. Swift declarations are indexed
    /// separately and manifest code is never evaluated.
    public func manifest() throws -> ProjectFile? {
        try check()
        let manifest = url.appendingPathComponent("Package.swift", isDirectory: false)
        let files = FileManager.default
        guard files.fileExists(atPath: manifest.path) else { return nil }
        guard try files.attributesOfItem(atPath: manifest.path)[.type] as? FileAttributeType == .typeRegular
        else { throw ProjectError.unsafeFile }
        var file = try ProjectFile(opening: manifest)
        guard file.file.path.utf8.elementsEqual(manifest.path.utf8) else { throw ProjectError.unsafeFile }
        try check()
        file.packageDirectory = self
        return file
    }
}
