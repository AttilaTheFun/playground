import Foundation

/// Edit-only changes that still need a person's approval to preview.
/// Persist the paths. In-flight builds use a fresh token for every edit,
/// including a second edit of a file already awaiting review.
public struct PreviewReview: Equatable, Sendable {
    private var marks: [String: UUID] = [:]

    public init(paths: [String] = []) {
        for path in paths { marks[path] = UUID() }
    }

    public var paths: [String] { marks.keys.sorted() }
    public var isEmpty: Bool { marks.isEmpty }
    public func contains(_ file: URL) -> Bool { marks[file.path] != nil }

    public mutating func set(_ file: URL, required: Bool) {
        marks[file.path] = required ? UUID() : nil
    }

    private func pending(in files: [URL]) -> Self {
        guard !isEmpty else { return self }
        var result = Self()
        for file in files {
            if let mark = marks[file.path] { result.marks[file.path] = mark }
        }
        return result
    }

    public func scoped(to folder: SwiftPackageFolder?, product: String, file: URL) -> Self {
        guard !isEmpty else { return self }
        guard let folder else { return pending(in: [file]) }
        let paths = folder.summary?.sourcePaths(for: product, in: folder.paths) ?? []
        return pending(in: paths.map { folder.root.appendingPathComponent($0) })
    }

    /// Review the target being previewed, independently of the Run selection.
    /// If membership is invalid, keep every mark and let the build explain why.
    public func scoped(to folder: SwiftPackageFolder?, previewing path: String, file: URL) -> Self {
        guard !isEmpty else { return self }
        guard let folder else { return pending(in: [file]) }
        guard let owner = try? folder.previewTarget(containing: path) else { return self }
        return pending(in: owner.modules.flatMap(\.inputs).map { folder.root.appendingPathComponent($0) })
    }

    /// Call only after a successful, still-current build. Reject the whole
    /// approval if a compiled input acquired a new mark while building.
    public func approving(_ request: Self, compiled: [URL]) -> Self? {
        guard pending(in: compiled) == request else { return nil }
        var result = self
        for path in request.marks.keys { result.marks[path] = nil }
        return result
    }
}
