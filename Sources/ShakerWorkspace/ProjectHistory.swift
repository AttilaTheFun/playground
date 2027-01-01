import Foundation

/// Orders source, inspector and agent edits in one open package. Drafts own
/// their text, so tracking a gesture here adds no second copy of a large file.
/// Paths are only used to ask the editor to select an already indexed source.
public struct ProjectHistory: Sendable {
    public struct Action: Sendable, Equatable {
        public let path: String
        fileprivate let step: UUID
        fileprivate let redo: Bool
    }

    private var past = [Action]()
    private var future = [Action]()
    private var suspended = [String: SourceDraft]()
    private var recent = [String]()
    private let fileLimit: Int
    private let byteLimit: Int

    public init() { self.init(fileLimit: 12, byteLimit: 32 * 1024 * 1024) }

    init(fileLimit: Int, byteLimit: Int) {
        self.fileLimit = fileLimit
        self.byteLimit = byteLimit
    }

    public func next(redo: Bool) -> Action? { redo ? future.last : past.last }

    /// Called only for authored changes, never on switching files, saving,
    /// applying an undo or reloading a file supplied by another editor.
    public mutating func record(_ draft: SourceDraft, at path: String) {
        guard !path.isEmpty else { return }
        future.removeAll(keepingCapacity: true)
        guard let step = draft.undoStep else {
            forget(path)
            return
        }
        let retained = draft.retainedSteps
        past.removeAll { $0.path == path && !retained.contains($0.step) }
        let entry = Action(path: path, step: step, redo: false)
        if past.last != entry {
            past.append(entry)
            if past.count > 100 { past.removeFirst(past.count - 100) }
        }
    }

    /// The caller can need to flush and switch files after reading next().
    /// Revalidate the action and the destination draft after that work.
    @discardableResult
    public mutating func apply(_ action: Action, at path: String, to draft: inout SourceDraft) -> Bool {
        guard path == action.path, next(redo: action.redo) == action else { return false }
        guard (action.redo ? draft.redoStep : draft.undoStep) == action.step else {
            forget(path)
            return false
        }
        if action.redo {
            future.removeLast()
            draft.redo()
            if draft.undoStep == action.step {
                past.append(Action(path: path, step: action.step, redo: false))
            }
        } else {
            past.removeLast()
            draft.undo()
            if draft.redoStep == action.step {
                future.append(Action(path: path, step: action.step, redo: true))
            }
        }
        let retained = draft.retainedSteps
        past.removeAll { $0.path == path && !retained.contains($0.step) }
        future.removeAll { $0.path == path && !retained.contains($0.step) }
        return true
    }

    public mutating func forget(_ path: String) {
        suspended[path] = nil
        recent.removeAll { $0 == path }
        past.removeAll { $0.path == path }
        future.removeAll { $0.path == path }
    }

    /// Keep only histories that were actually edited in this session.
    /// The next file may already be in the cache. Do not evict it on the
    /// way to restoring it.
    public mutating func suspend(_ draft: SourceDraft, at path: String, opening: String? = nil) {
        guard !path.isEmpty, draft.canUndo || draft.canRedo else { return }
        var saved = draft
        saved.endTyping()
        recent.removeAll { $0 == path }
        recent.append(path)
        suspended[path] = saved
        while recent.count > fileLimit || suspended.values.reduce(0, { $0 + $1.retainedBytes }) > byteLimit {
            guard let oldest = recent.first(where: { $0 != opening }) else { break }
            forget(oldest)
        }
    }

    public mutating func restore(_ path: String, contents: String) -> SourceDraft {
        recent.removeAll { $0 == path }
        guard let saved = suspended.removeValue(forKey: path),
              saved.text.utf8.elementsEqual(contents.utf8) else {
            forget(path)
            return SourceDraft(contents)
        }
        return saved
    }
}
