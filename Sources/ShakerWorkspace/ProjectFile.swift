import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum ProjectError: LocalizedError, CustomStringConvertible {
    public var errorDescription: String? { description }

    case missing, ambiguous, unsafeFile, oversized, invalidText, conflict, busy, lockUnavailable

    public var description: String {
        switch self {
        case .missing: "Select a Swift source or .shaker document."
        case .ambiguous: "Multiple projects found. Select one file explicitly."
        case .unsafeFile: "Choose a regular project file inside the selected folder."
        case .oversized: "Project file exceeds 64 MiB."
        case .invalidText: "Swift source must be UTF-8."
        case .lockUnavailable: "Could not lock this file for saving. Keep a local copy and compare changes before retrying."
        case .busy: "Another writer is saving the file. Refresh before trying again."
        case .conflict: "The file changed on disk. Review those changes before saving."
        }
    }
}

/// A single user-selected entry point. Repository discovery is informational.
/// No Git commands, hooks or project code run when opening a project.
public struct ProjectFile: Sendable {
    public let file: URL
    public let root: URL
    /// Copies, including an edit parked while switching files, retain the
    /// package they came from even if another checkout takes its path.
    var packageDirectory: PackageDirectory?
    public var isSwift: Bool { file.pathExtension.lowercased() == "swift" }
    /// A file can be offered to the single-source player even when its
    /// enclosing package is open. SwiftPM manifests are only for editing.
    public var isPlayerSource: Bool {
        isSwift && !Self.isManifest(file)
    }

    /// Check both the editor and the current checkout at each share step.
    public func savedPlayerSource(matching text: String) -> Data? {
        guard isPlayerSource, text.utf8.elementsEqual(original),
              (try? readCurrent()) == original else { return nil }
        return original
    }

    public private(set) var original: Data
    public var draft: Data
    public var hasUnsavedChanges: Bool { draft != original }

    public init(opening url: URL, sceneOnly: Bool = false) throws {
        let manager = FileManager.default
        let selected = url.standardizedFileURL
        guard selected.isFileURL else { throw ProjectError.unsafeFile }
        var directory: ObjCBool = false
        guard manager.fileExists(atPath: selected.path, isDirectory: &directory) else {
            throw ProjectError.missing
        }
        let entry: URL
        if directory.boolValue {
            let children = try manager.contentsOfDirectory(
                at: selected, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            let projects = children.filter {
                Self.supports($0) && !Self.isManifest($0) && (!sceneOnly || $0.pathExtension.lowercased() == "shaker")
            }
            let named = projects.filter { ["main.swift", "scene.shaker"].contains($0.lastPathComponent.lowercased()) }
            let candidates = named.isEmpty ? projects : named
            guard let first = candidates.first else { throw ProjectError.missing }
            guard candidates.count == 1 else { throw ProjectError.ambiguous }
            entry = first
        } else {
            guard Self.supports(selected), !sceneOnly || selected.pathExtension.lowercased() == "shaker" else { throw ProjectError.missing }
            entry = selected
        }
        root = entry.deletingLastPathComponent().resolvingSymlinksInPath()
        file = root.appendingPathComponent(entry.lastPathComponent)
        let bytes = try Self.read(file)
        original = bytes
        draft = bytes
    }

    private static func supports(_ url: URL) -> Bool {
        ["swift", "shaker"].contains(url.pathExtension.lowercased())
    }

    private static func isManifest(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return name == "package.swift" || (name.hasPrefix("package@swift-") && name.hasSuffix(".swift"))
    }

    private static func check(_ bytes: Data, file: URL) throws {
        guard bytes.count <= 64 * 1024 * 1024 else { throw ProjectError.oversized }
        if file.pathExtension.lowercased() == "swift", String(data: bytes, encoding: .utf8) == nil {
            throw ProjectError.invalidText
        }
    }

    private static func read(_ file: URL) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        // Two names that Swift compares as equal can identify different
        // checkout entries. Keep a draft bound to the original path bytes.
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              file.resolvingSymlinksInPath().path.utf8.elementsEqual(file.path.utf8)
        else { throw ProjectError.unsafeFile }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var data = Data()
        while let part = try handle.read(upToCount: 1_048_576), !part.isEmpty {
            guard data.count + part.count <= 64 * 1024 * 1024 else { throw ProjectError.oversized }
            data.append(part)
        }
        try check(data, file: file)
        return data
    }

    private func readCurrent() throws -> Data {
        try packageDirectory?.check()
        let current = try Self.read(file)
        try packageDirectory?.check()
        return current
    }

    /// Reload a clean buffer, accept an identical external save, or keep
    /// both versions untouched when local and external edits diverge.
    @discardableResult
    public mutating func refresh() throws -> Bool {
        let current = try readCurrent()
        guard current != original else { return false }
        guard !hasUnsavedChanges || current == draft else { throw ProjectError.conflict }
        original = current
        draft = current
        return true
    }

    public mutating func save() throws {
        try packageDirectory?.check()
        try Self.check(draft, file: file)
        guard hasUnsavedChanges else {
            try refresh()
            return
        }
        #if canImport(Darwin) || canImport(Glibc)
        // Shaker writers share the file itself as a lock. Never wait on
        // the UI thread or leave a lock file in the user's checkout.
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw ProjectError.unsafeFile }
        defer { close(fd) }
        var held = stat()
        guard fstat(fd, &held) == 0, held.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw ProjectError.unsafeFile
        }
        // An atomic rename can otherwise replace a read-only file in a
        // writable directory, even though the file itself is protected.
        guard held.st_mode & 0o222 != 0, FileManager.default.isWritableFile(atPath: file.path) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw errno == EWOULDBLOCK ? ProjectError.busy : ProjectError.lockUnavailable
        }
        // An earlier save may have replaced the file between open and
        // flock. A lock on that old inode cannot protect the replacement.
        var current = stat()
        guard lstat(file.path, &current) == 0,
              held.st_dev == current.st_dev, held.st_ino == current.st_ino else {
            throw ProjectError.conflict
        }
        #endif
        try refresh()
        guard hasUnsavedChanges else { return }
        try draft.write(to: file, options: .atomic)
        original = draft
    }

    /// Recognize ordinary checkouts and gitfiles used by worktrees and
    /// submodules. Never follow the gitfile to access a different directory.
    public var repository: URL? {
        repository(searchParents: packageDirectory == nil)
    }

    func repository(searchParents: Bool) -> URL? {
        do { try packageDirectory?.check() } catch { return nil }
        var folder = root
        let manager = FileManager.default
        while true {
            let marker = folder.appendingPathComponent(".git")
            let attributes = try? manager.attributesOfItem(atPath: marker.path)
            switch attributes?[.type] as? FileAttributeType {
            case .typeDirectory:
                if manager.fileExists(atPath: marker.appendingPathComponent("HEAD").path) { return folder }
            case .typeRegular:
                if let handle = try? FileHandle(forReadingFrom: marker) {
                    defer { try? handle.close() }
                    if let prefix = try? handle.read(upToCount: 8), prefix == Data("gitdir: ".utf8) {
                        return folder
                    }
                }
            default: break
            }
            // File-provider URLs can keep producing new URLs above the
            // volume root. Only continue when a path component was removed.
            guard folder.path != "/", searchParents || folder.path != packageDirectory?.url.path else { return nil }
            let parent = folder.deletingLastPathComponent()
            guard !parent.path.isEmpty, parent.path.utf8.count < folder.path.utf8.count else { return nil }
            folder = parent
        }
    }
}
