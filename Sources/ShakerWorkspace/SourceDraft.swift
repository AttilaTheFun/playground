import Foundation

/// The editor owns one draft. An agent edit is one undo step. A run of
/// typing ends on save, undo, redo, or an edit by another participant.
public struct SourceDraft: Sendable {
    public private(set) var text: String
    public private(set) var revision = UUID().uuidString
    private var typing = false
    private var past = History()
    private var future = History()

    public init(_ text: String = "") { self.text = text }

    // Bound both retained bytes and entry count, including for large pastes.
    fileprivate static let historyBudget = 8 * 1024 * 1024
    private struct History: Sendable {
        struct Entry: Sendable {
            let id: UUID
            let value: String
        }
        var values: [Entry] = []
        var bytes = 0
        mutating func push(_ value: String, id: UUID = UUID()) {
            values.append(Entry(id: id, value: value))
            bytes += value.utf8.count
            while bytes > SourceDraft.historyBudget || values.count > 100 {
                bytes -= values.removeFirst().value.utf8.count
            }
        }
        mutating func pop() -> Entry? {
            guard let entry = values.popLast() else { return nil }
            bytes -= entry.value.utf8.count
            return entry
        }
    }

    // One stable identity for a typing group, a gesture or an agent edit.
    // Undo moves that identity between stacks. Revisions always change.
    var undoStep: UUID? { past.values.last?.id }
    var redoStep: UUID? { future.values.last?.id }
    var retainedSteps: Set<UUID> {
        Set(past.values.map(\.id) + future.values.map(\.id))
    }
    var retainedBytes: Int { past.bytes + future.bytes + text.utf8.count }

    public var canUndo: Bool { !past.values.isEmpty }
    public var canRedo: Bool { !future.values.isEmpty }
    /// Only a group of keystrokes needs a short delay before a live build.
    public var isTyping: Bool { typing }

    public mutating func type(_ value: String) {
        guard !text.utf8.elementsEqual(value.utf8) else { return }
        if !typing { past.push(text) }
        future = History()
        move(to: value)
        typing = true
    }

    public mutating func endTyping() { typing = false }

    public mutating func undo() {
        guard let previous = past.pop() else { return }
        future.push(text, id: previous.id)
        move(to: previous.value)
    }

    public mutating func redo() {
        guard let next = future.pop() else { return }
        past.push(text, id: next.id)
        move(to: next.value)
    }

    /// Replace a complete draft in one operation. Visual tools and agents
    /// have the same undo boundary, even in the middle of a typing group.
    public mutating func replace(_ value: String) {
        guard !text.utf8.elementsEqual(value.utf8) else { return }
        past.push(text)
        future = History()
        move(to: value)
    }

    private mutating func move(to value: String) {
        text = value
        // Even undoing back to identical bytes invalidates old edit requests.
        revision = UUID().uuidString
        typing = false
    }
}

/// Authority for one visible document. The host revokes this before switching
/// documents. No disk read, save, build or repository access is granted.
@MainActor public final class EditorConnection {
    public struct Snapshot: Sendable {
        public let file: String
        public let source: String
        public let revision: String
    }

    public enum Failure: Error, CustomStringConvertible {
        case disconnected, stale, invalidSource, historyLimit
        public var description: String {
            switch self {
            case .disconnected: "The editor disconnected this session."
            case .stale: "The draft changed. Inspect it again before editing."
            case .historyLimit: "This file is too large to undo a live edit. Use a Git checkout instead."
            case .invalidSource: "Live editing requires Swift text without null characters."
            }
        }
    }

    private let filename: String
    private var read: (@MainActor () -> SourceDraft)?
    private var write: (@MainActor (SourceDraft) -> Void)?

    public init(file: URL, read: @escaping @MainActor () -> SourceDraft,
                write: @escaping @MainActor (SourceDraft) -> Void) {
        filename = file.lastPathComponent
        self.read = read
        self.write = write
    }

    public func disconnect() {
        read = nil
        write = nil
    }

    public func inspect() throws -> Snapshot {
        guard let draft = read?() else { throw Failure.disconnected }
        guard !draft.text.utf8.contains(0) else { throw Failure.invalidSource }
        return Snapshot(file: filename, source: draft.text, revision: draft.revision)
    }

    /// No suspension point between checking the revision and committing.
    public func replace(_ source: String, revision: String) throws -> Snapshot {
        guard var draft = read?(), let write else { throw Failure.disconnected }
        guard revision == draft.revision else { throw Failure.stale }
        guard !draft.text.utf8.contains(0), !source.utf8.contains(0) else { throw Failure.invalidSource }
        guard draft.text.utf8.count <= SourceDraft.historyBudget,
              source.utf8.count <= SourceDraft.historyBudget else { throw Failure.historyLimit }
        draft.replace(source)
        write(draft)
        return Snapshot(file: filename, source: draft.text, revision: draft.revision)
    }
}
