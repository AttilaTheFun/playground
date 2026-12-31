import Dispatch
import Foundation

/// One session per editor. Typing can continue during a save. The result
/// advances only the file's disk baseline, never the editor's Undo history.
@MainActor public final class EditorAutosave {
    public enum Failure: LocalizedError {
        case recovery, capacity, overlap, changed
        public var errorDescription: String? {
            switch self {
            case .recovery: "Couldn’t keep a recovery copy. Check storage and folder permissions."
            case .capacity:
                "Open editors need more than 1,000 recovery copies or 128 MiB. Close other editors or save your edits elsewhere before retrying."
            case .overlap:
                "This project overlaps the Shaker Backups folder. To keep recovery copies outside your project, open a smaller folder or save your edits elsewhere."
            case .changed: "The open file changed while saving. Your edits are still in the editor."
            }
        }
    }

    private static let writer = AutosaveWriter()
    public let directory: URL
    private var copies: [Data: Baseline] = [:]
    public private(set) var pending: Write?

    public init(applicationSupport: URL) {
        // The home directory itself may be linked. Only this host-provided
        // prefix is resolved. Neither backup component may be redirected.
        directory = applicationSupport.resolvingSymlinksInPath()
            .appendingPathComponent("Shaker Backups", isDirectory: true)
            .appendingPathComponent("Before Autosave", isDirectory: true)
    }

    /// Only a write that followed our own last save can reuse its backup.
    /// Refreshing or reopening an external version establishes a new baseline.
    fileprivate struct Baseline: Sendable {
        let saved: Data
        let package: String?
        let copy: URL
    }

    /// An immutable request with a single result, written on the serial
    /// queue before leaving the group. Readers synchronize through the group.
    public final class Write: @unchecked Sendable {
        fileprivate let base: ProjectFile
        private let group = DispatchGroup()
        private var result: Result<(ProjectFile, URL?), any Error>?

        fileprivate init(_ file: ProjectFile, in directory: URL, existing: Baseline?,
                         writer: AutosaveWriter, editor: EditorAutosave) {
            base = file
            group.enter()
            writer.queue.async { [self] in
                result = Result {
                    try Self.persist(file, in: directory, existing: existing, writer: writer, editor: editor)
                }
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

        private static func persist(_ input: ProjectFile, in directory: URL, existing: Baseline?,
                                    writer: AutosaveWriter, editor: EditorAutosave) throws -> (ProjectFile, URL?) {
            var file = input
            try file.refresh()
            // A matching external write won the race. We didn't write this
            // version, so the next edit must take a copy of it first.
            guard file.hasUnsavedChanges else { return (file, nil) }
            let history: AutosaveHistory
            let copy: URL
            let expired: [URL]
            do {
                history = try AutosaveHistory(directory: directory, for: file)
                if let existing, existing.package == file.packageDirectory?.identity,
                   existing.saved == file.original, history.contains(existing.copy) {
                    copy = existing.copy
                    expired = []
                } else {
                    expired = try history.expired(adding: file.original.count, keeping: writer.protectedNames())
                    copy = try history.backUp(file)
                }
            } catch let error as Failure { throw error }
            catch { throw Failure.recovery }

            do {
                // ProjectFile checks the checkout and original bytes again
                // under the file lock, then replaces the file atomically.
                try file.save()
            } catch {
                if copy != existing?.copy { history.remove(copy) }
                throw error
            }
            writer.protect(copy, for: editor)
            for url in expired { history.remove(url) }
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
        let write = Write(input, in: directory, existing: copies[Data(file.file.path.utf8)],
                          writer: Self.writer, editor: self)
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
        let key = Data(saved.file.path.utf8)
        copies[key] = nil
        // Keep the active file and a small working set. Forgetting a
        // baseline only requires another recovery copy on the next edit.
        // Even the largest single source must remain editable in place.
        if copies.values.reduce(saved.original.count, { $0 + $1.saved.count }) > 16 * 1024 * 1024 {
            copies.removeAll()
        }
        copies[key] = copy.map {
            Baseline(saved: saved.original, package: saved.packageDirectory?.identity, copy: $0)
        }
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

/// Every editor uses this queue. Register the copy before the next write
/// starts, including when the UI has yet to consume the first completion.
private final class AutosaveWriter: @unchecked Sendable {
    let queue = DispatchQueue(label: "Shaker.EditorAutosave", qos: .userInitiated)
    private struct Pin { weak var editor: EditorAutosave? }
    private var pins: [String: Pin] = [:]

    func protect(_ url: URL, for editor: EditorAutosave) {
        dispatchPrecondition(condition: .onQueue(queue))
        pins[url.lastPathComponent] = Pin(editor: editor)
    }

    func protectedNames() -> Set<String> {
        dispatchPrecondition(condition: .onQueue(queue))
        pins = pins.filter { $0.value.editor != nil }
        return Set(pins.keys)
    }
}

private struct AutosaveHistory {
    let folder: PackageDirectory

    init(directory: URL, for file: ProjectFile) throws {
        let project = file.packageDirectory?.url ?? file.root
        let parent = directory.deletingLastPathComponent()
        let base = parent.deletingLastPathComponent()
        guard base.isFileURL, base.path.utf8.elementsEqual(base.resolvingSymlinksInPath().path.utf8)
        else { throw ProjectError.unsafeFile }
        guard !directory.pathComponents.starts(with: project.pathComponents),
              !file.file.pathComponents.starts(with: directory.pathComponents)
        else { throw EditorAutosave.Failure.overlap }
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

    /// Reserve space for open editors and the proposed copy before touching
    /// the source. Only after saving successfully may we retire the excess.
    func expired(adding size: Int, keeping protected: Set<String>) throws -> [URL] {
        try folder.check()
        // URL enumeration on macOS can reintroduce /private. Keep the
        // same checked parent spelling for creation and for pruning.
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.url.path)
        var slots = 1_000 - 1
        var bytes = 128 * 1024 * 1024 - size
        var recent: [(url: URL, date: Date, size: Int)] = []
        for name in files where name.hasSuffix(".swift") {
            let url = folder.url.appendingPathComponent(name, isDirectory: false)
            let label = url.deletingPathExtension().lastPathComponent
            guard label.hasPrefix("Original — "), label.dropLast(36).hasSuffix(" — "), UUID(uuidString: String(label.suffix(36))) != nil,
                  let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  let date = attrs[.modificationDate] as? Date,
                  let size = attrs[.size] as? NSNumber else { continue }
            if protected.contains(url.lastPathComponent) {
                guard slots > 0, size.intValue <= bytes else { throw EditorAutosave.Failure.capacity }
                slots -= 1
                bytes -= size.intValue
            } else {
                recent.append((url, date, size.intValue))
            }
        }
        var expired: [URL] = []
        for file in recent.sorted(by: { $0.date > $1.date }) {
            if slots > 0, file.size <= bytes {
                slots -= 1
                bytes -= file.size
            } else {
                expired.append(file.url)
            }
        }
        return expired
    }
}
