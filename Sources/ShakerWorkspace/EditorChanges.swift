import Foundation

/// A close decision belongs to the exact edits the user was asked about.
/// A modal prompt can service other events, including a new agent edit.
public struct EditorChanges: Sendable {
    public enum Choice { case save, cancel, discard }

    public enum Failure: Error, CustomStringConvertible {
        case changed
        case cannotSave(String, String)

        public var description: String {
            switch self {
            case .changed: "The edits changed while you were deciding. Review them before closing."
            case .cannotSave(let name, let reason): "Couldn’t save “\(name)”. \(reason)"
            }
        }
    }

    private struct Edit: Sendable {
        let name: String
        let file: ProjectFile
        let active: Bool
    }

    private let edits: [Edit]
    private let revision: String
    public var names: [String] { edits.map(\.name) }

    public init(file: ProjectFile?, draft: SourceDraft, package: SwiftPackageFolder?) {
        revision = draft.revision
        var edits: [Edit] = []
        if var file, !file.original.elementsEqual(draft.text.utf8) {
            file.draft = Data(draft.text.utf8)
            let name = package.map { String(file.file.path.dropFirst($0.root.path.count).drop(while: { $0 == "/" })) }
                ?? file.file.lastPathComponent
            edits.append(Edit(name: name, file: file, active: true))
        }
        if let package {
            for (name, file) in package.drafts.sorted(by: { $0.key < $1.key }) {
                edits.append(Edit(name: name, file: file, active: false))
            }
        }
        self.edits = edits
    }

    /// Finish any in-flight write before inspecting the editor. Even a
    /// successful flush of the visible file can leave another draft parked.
    /// Return the exact changes a deferred discard would have to authorize.
    public static func beforeLeaving(flush: () -> Bool, inspect: () -> Self,
                                     proceed: () -> Void) -> Self? {
        let saved = flush()
        let changes = inspect()
        guard saved, changes.edits.isEmpty else { return changes }
        proceed()
        return nil
    }

    private func matches(_ current: Self) -> Bool {
        revision == current.revision && edits.count == current.edits.count &&
        zip(edits, current.edits).allSatisfy { a, b in
            a.active == b.active && a.file.file.path.utf8.elementsEqual(b.file.file.path.utf8)
                && a.file.packageDirectory?.identity == b.file.packageDirectory?.identity
                && a.file.original == b.file.original && a.file.draft == b.file.draft
        }
    }

    /// Discard only authorizes leaving. The caller may still fail to open a
    /// destination, in which case the old editor must have its edits and Undo.
    public func resolve(_ choice: Choice, file: inout ProjectFile?, draft: SourceDraft,
                        package: inout SwiftPackageFolder?,
                        save: (inout ProjectFile) throws -> Void = { try $0.save() }) throws -> Bool {
        guard choice != .cancel else { return false }
        guard matches(Self(file: file, draft: draft, package: package)) else { throw Failure.changed }
        guard choice == .save else { return true }

        // Find existing conflicts before writing anything. Each atomic save
        // checks again under its file lock. If a later write fails, acknowledge
        // only completed saves and keep every remaining draft in the editor.
        for edit in edits {
            var candidate = edit.file
            do { try candidate.refresh() }
            catch { throw Self.failure(edit.name, error) }
        }
        for edit in edits {
            var candidate = edit.file
            do {
                try save(&candidate)
                if edit.active { file = candidate }
                else { try package?.storeDraft(candidate, at: edit.name) }
            } catch { throw Self.failure(edit.name, error) }
        }
        return true
    }

    private static func failure(_ name: String, _ error: Error) -> Failure {
        .cannotSave(name, (error as? ProjectError)?.description ?? error.localizedDescription)
    }
}
