import Foundation
import ShakerEditorDescription
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

extension GuestEditorCatalog.Entry {
    public func load(in package: SwiftPackageFolder) throws -> GuestEditorArtifact {
        guard let artifactPath, let inventory = package.inventory, inventory.omission == nil,
              inventory.resourcePaths.contains(artifactPath) else { throw GuestEditorArtifact.Failure.missing }
        let data = try ProjectExport.read(artifactPath, in: package.directory, limit: GuestEditorArtifact.limit)
        return try GuestEditorArtifact(name: artifactPath, data: data)
    }
}

extension GuestEditorCatalog {
    public init(configuration: EditorConfiguration, inventory: PackageInventory?) {
        self.init(configuration: configuration, resourcePaths: inventory?.omission == nil ? Set(inventory?.resourcePaths ?? []) : [])
    }

    public init(package: SwiftPackageFolder) throws {
        guard package.paths.contains("Editor.swift") else {
            self.init(configuration: .standard, inventory: package.inventory)
            return
        }
        let data = try ProjectExport.read("Editor.swift", in: package.directory, limit: 65_536)
        guard let text = String(data: data, encoding: .utf8) else { throw ProjectError.invalidText }
        self.init(configuration: try EditorConfiguration(manifest: text), inventory: package.inventory)
    }
}

/// The immutable bytes selected for review are also the bytes given to the
/// interpreter. Changes to the path after loading cannot replace them.
public struct GuestEditorArtifact: Sendable {
    public enum Failure: LocalizedError {
        case missing, invalid
        public var errorDescription: String? {
            switch self {
            case .missing: "Choose a local Wasm editor file."
            case .invalid: "Choose a WebAssembly 1 module up to 32 MiB."
            }
        }
    }
    static let limit = 32 * 1024 * 1024
    public let name: String
    public let data: Data

    fileprivate init(name: String, data: Data) throws {
        guard data.count <= Self.limit, data.starts(with: [0, 97, 115, 109, 1, 0, 0, 0])
        else { throw Failure.invalid }
        self.name = name
        self.data = data
    }

    /// Only use for a single file explicitly selected by the person opening
    /// the editor. Security-scoped access is held by the caller during this read.
    public init(selected url: URL) throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "wasm",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              ["", "localhost"].contains(url.host?.lowercased() ?? ""), !url.path.utf8.contains(0),
              !url.pathComponents.contains(".."), !url.pathComponents.contains(".")
        else { throw Failure.invalid }
        #if canImport(Darwin) || canImport(Glibc)
        // A sandboxed file picker can grant this file without allowing its
        // parent directory to be opened. Retain only the selected descriptor.
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw ProjectExportError.unsafePath }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_nlink == 1 else { throw ProjectExportError.unsafePath }
        guard info.st_size >= 8, info.st_size <= Self.limit else { throw Failure.invalid }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        var bytes = Data()
        while bytes.count < info.st_size {
            try Task.checkCancellation()
            let step = min(1_048_576, Int(info.st_size) - bytes.count)
            guard let chunk = try handle.read(upToCount: step), !chunk.isEmpty else { throw ProjectExportError.changed }
            bytes.append(chunk)
        }
        guard fstat(fd, &info) == 0, info.st_size == bytes.count, info.st_nlink == 1
        else { throw ProjectExportError.changed }
        try self.init(name: url.lastPathComponent, data: bytes)
        #else
        throw Failure.missing
        #endif
    }
}
