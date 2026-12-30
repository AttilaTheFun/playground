import Dispatch
import Foundation

/// One session per editor. Typing can continue during a save. The result
/// advances only the file's disk baseline, never the editor's Undo history.
@MainActor public final class EditorAutosave {
    public enum Failure: LocalizedError {
        case recovery, changed
        public var errorDescription: String? {
            switch self {
            case .recovery: "Couldn’t keep a recovery copy. Check storage and folder permissions."
            case .changed: "The open file changed while saving. Your edits are still in the editor."
            }
        }
    }

    private static let queue = DispatchQueue(label: "Shaker.EditorAutosave", qos: .userInitiated)
    public let directory: URL
    private var copies: [Data: URL] = [:]
    public private(set) var pending: Write?

    public init(applicationSupport: URL) {
        directory = applicationSupport.appendingPathComponent("Shaker Backups", isDirectory: true)
            .appendingPathComponent("Before Autosave", isDirectory: true)
    }

    /// An immutable request with a single result, written on the serial
    /// queue before leaving the group. Readers synchronize through the group.
    public final class Write: @unchecked Sendable {
        fileprivate let base: ProjectFile
        private let group = DispatchGroup()
        private var result: Result<(ProjectFile, URL?), any Error>?

        fileprivate init(_ file: ProjectFile, in directory: URL, existing: URL?, on queue: DispatchQueue) {
            base = file
            group.enter()
            queue.async { [self] in
                result = Result { try Self.persist(file, in: directory, existing: existing) }
                group.leave()
            }
        }

        public func wait() async {
            await withCheckedContinuation { continuation in
                group.notify(queue: .global()) { continuation.resume() }
            }
        }

        fileprivate func finish() throws -> (ProjectFile, URL?) {
            group.wait()
            guard let result else { throw Failure.changed }
            return try result.get()
        }

        private static func persist(_ input: ProjectFile, in directory: URL, existing: URL?) throws -> (ProjectFile, URL?) {
            var file = input
            try file.refresh()
            guard file.hasUnsavedChanges else { return (file, existing) }
            let history: AutosaveHistory
            let copy: URL
            do {
                history = try AutosaveHistory(directory: directory, for: file)
                if let existing, history.contains(existing) { copy = existing }
                else { copy = try history.backUp(file) }
            } catch { throw Failure.recovery }

            do {
                // ProjectFile checks the checkout and original bytes again
                // under the file lock, then replaces the file atomically.
                try file.save()
            } catch {
                if copy != existing { history.remove(copy) }
                throw error
            }
            if copy != existing { history.prune(keeping: copy) }
            return (file, copy)
        }
    }

    /// There is at most one pending write. Finish it before taking the
    /// baseline for the next edit. A clean draft creates no backup.
    @discardableResult
    public func begin(file: ProjectFile, draft: SourceDraft) throws -> Write? {
        guard pending == nil else { throw ProjectError.busy }
        guard !file.original.elementsEqual(draft.text.utf8) else { return nil }
        var input = file
        input.draft = Data(draft.text.utf8)
        let write = Write(input, in: directory, existing: copies[Data(file.file.path.utf8)], on: Self.queue)
        pending = write
        return write
    }

    /// A synchronous Close, Quit or document switch may already have
    /// consumed this result. A late completion cannot claim the next file.
    @discardableResult
    public func finish(_ write: Write, file: inout ProjectFile?) throws -> Bool {
        guard write === pending else { return false }
        pending = nil
        let (saved, copy) = try write.finish()
        guard let open = file, open.file.path.utf8.elementsEqual(write.base.file.path.utf8),
              open.packageDirectory?.identity == write.base.packageDirectory?.identity,
              open.original == write.base.original else { throw Failure.changed }
        copies[Data(saved.file.path.utf8)] = copy
        file = saved
        return true
    }

    /// Flush the newest text, including a last keystroke or Undo that
    /// arrived before the asynchronous completion or debounce fired.
    public func flush(file: inout ProjectFile?, draft: SourceDraft) throws {
        if let pending { try finish(pending, file: &file) }
        if let current = file, let write = try begin(file: current, draft: draft) {
            try finish(write, file: &file)
        }
    }
}

private struct AutosaveHistory {
    let folder: PackageDirectory

    init(directory: URL, for file: ProjectFile) throws {
        let project = file.packageDirectory?.url ?? file.root
        let parent = directory.deletingLastPathComponent()
        let base = parent.deletingLastPathComponent()
        guard base.isFileURL, !directory.path.utf8.starts(with: (project.path + "/").utf8),
              !file.file.path.utf8.starts(with: (directory.path + "/").utf8),
              base.path.utf8.elementsEqual(base.resolvingSymlinksInPath().path.utf8)
        else { throw ProjectError.unsafeFile }
        let fm = FileManager.default
        for url in [parent, directory] {
            if !fm.fileExists(atPath: url.path) {
                try fm.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            }
            guard try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory,
                  url.path.utf8.elementsEqual(url.resolvingSymlinksInPath().path.utf8)
            else { throw ProjectError.unsafeFile }
        }
        guard let checked = try PackageDirectory(opening: directory, matching: directory.path)
        else { throw ProjectError.unsafeFile }
        folder = checked
    }

    func contains(_ url: URL) -> Bool {
        guard url.deletingLastPathComponent().path.utf8.elementsEqual(folder.url.path.utf8),
              (try? folder.check()) != nil,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        else { return false }
        return attrs[.type] as? FileAttributeType == .typeRegular
    }

    func backUp(_ file: ProjectFile) throws -> URL {
        try folder.check()
        let project = (file.packageDirectory?.url ?? file.root).lastPathComponent
        var label = "\(project) — \(file.file.deletingPathExtension().lastPathComponent)"
        while label.utf8.count > 180 { label.removeLast() }
        let target = folder.url.appendingPathComponent("Original — \(label) — \(UUID().uuidString).swift")
        try file.original.write(to: target, options: .withoutOverwriting)
        do {
            try folder.check()
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        } catch {
            remove(target)
            throw error
        }
        return target
    }

    func remove(_ url: URL) {
        if contains(url) { try? FileManager.default.removeItem(at: url) }
    }

    /// Only successful edits can retire old recovery copies. Never descend
    /// into folders, follow links, or count unrelated files toward the cap.
    func prune(keeping current: URL, countLimit: Int = 128, byteLimit: Int = 128 * 1024 * 1024) {
        guard (try? folder.check()) != nil,
              let files = try? FileManager.default.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: nil)
        else { return }
        var recent: [(url: URL, date: Date, size: Int)] = []
        for url in files where url.pathExtension == "swift" {
            let label = url.deletingPathExtension().lastPathComponent
            guard label.hasPrefix("Original — "), label.dropLast(36).hasSuffix(" — "), UUID(uuidString: String(label.suffix(36))) != nil,
                  let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  let date = attrs[.modificationDate] as? Date,
                  let size = attrs[.size] as? NSNumber else { continue }
            recent.append((url, date, size.intValue))
        }
        recent.sort { a, b in
            if a.url == current { return b.url != current }
            if b.url == current { return false }
            return a.date > b.date
        }
        var bytes = byteLimit
        for (i, file) in recent.enumerated() {
            if i >= countLimit || file.size > bytes { remove(file.url) }
            else { bytes -= file.size }
        }
    }
}
