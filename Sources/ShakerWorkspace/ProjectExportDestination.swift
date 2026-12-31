import Foundation

/// Capture the destination immediately after the native save panel, which
/// owns replacement consent. Recheck it after a potentially long build.
public struct ProjectExportDestination: Sendable {
    private let url: URL
    private let parent: String
    private let approved: Revision?

    public init(approvedBySavePanel url: URL) throws {
        guard url.isFileURL, !url.hasDirectoryPath, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, !url.path.utf8.contains(0),
              ["", "localhost"].contains(url.host?.lowercased() ?? "") else {
            throw ProjectExportError.unsafePath
        }
        self.url = url
        parent = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        approved = try Self.revision(of: url)
    }

    public func write(_ data: Data) throws {
        try Task.checkCancellation()
        guard parent.utf8.elementsEqual(url.deletingLastPathComponent().resolvingSymlinksInPath().path.utf8),
              try Self.revision(of: url) == approved else { throw ProjectExportError.changed }
        try data.write(to: url, options: approved == nil ? .withoutOverwriting : .atomic)
    }

    private struct Revision: Equatable, Sendable {
        let device, file, size: UInt64
        let modified: Date
    }

    private static func revision(of url: URL) throws -> Revision? {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else { return nil }
        let info = try files.attributesOfItem(atPath: url.path)
        guard info[.type] as? FileAttributeType == .typeRegular,
              let file = info[.systemFileNumber] as? NSNumber,
              let device = info[.systemNumber] as? NSNumber,
              let modified = info[.modificationDate] as? Date,
              let size = info[.size] as? NSNumber else { throw ProjectExportError.unsafePath }
        return Revision(device: device.uint64Value, file: file.uint64Value, size: size.uint64Value, modified: modified)
    }
}
