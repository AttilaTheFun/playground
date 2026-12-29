import Foundation

public enum ProjectError: Error, CustomStringConvertible {
    case missing, ambiguous, unsafeFile, oversized, invalidText, conflict

    public var description: String {
        switch self {
        case .missing: "Select a Swift source or .shaker document."
        case .ambiguous: "Multiple projects found. Select one file explicitly."
        case .unsafeFile: "Choose a regular project file inside the selected folder."
        case .oversized: "Project file exceeds 64 MiB."
        case .invalidText: "Swift source must be UTF-8."
        case .conflict: "The file changed on disk. Review those changes before saving."
        }
    }
}

/// A single user-selected entry point. Repository discovery is informational.
/// No Git commands, hooks or project code run when opening a project.
public struct ProjectFile: Sendable {
    public let file: URL
    public let root: URL
    public var isSwift: Bool { file.pathExtension.lowercased() == "swift" }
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
                Self.supports($0) && (!sceneOnly || $0.pathExtension.lowercased() == "shaker")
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

    private static func check(_ bytes: Data, file: URL) throws {
        guard bytes.count <= 64 * 1024 * 1024 else { throw ProjectError.oversized }
        if file.pathExtension.lowercased() == "swift", String(data: bytes, encoding: .utf8) == nil {
            throw ProjectError.invalidText
        }
    }

    private static func read(_ file: URL) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              file.resolvingSymlinksInPath().path == file.path else { throw ProjectError.unsafeFile }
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

    /// Reload a clean buffer, accept an identical external save, or keep
    /// both versions untouched when local and external edits diverge.
    @discardableResult
    public mutating func refresh() throws -> Bool {
        let current = try Self.read(file)
        guard current != original else { return false }
        guard !hasUnsavedChanges || current == draft else { throw ProjectError.conflict }
        original = current
        draft = current
        return true
    }

    public mutating func save() throws {
        try Self.check(draft, file: file)
        try refresh()
        guard hasUnsavedChanges else { return }
        try draft.write(to: file, options: .atomic)
        original = draft
    }

    /// Recognize ordinary checkouts and gitfiles used by worktrees and
    /// submodules. Never follow the gitfile to access a different directory.
    public var repository: URL? {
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
            let parent = folder.deletingLastPathComponent()
            guard parent.path != folder.path, !parent.path.isEmpty else { return nil }
            folder = parent
        }
    }
}
