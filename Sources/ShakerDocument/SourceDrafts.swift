import Foundation

/// Working copies stay outside scene undo. An inspector undo must never
/// roll back text typed since the scene edit.
public struct SourceDrafts: Sendable {
    public let id = UUID()
    private var edits: [String: String] = [:]
    private var saved: [String: String] = [:]
    public private(set) var unsaved: Set<String> = []

    public init() {}

    public func text(for path: String, in document: Document) -> String? {
        edits[path] ?? document.drafts?[path] ?? document.sources[path]
    }

    public mutating func edit(_ text: String, at path: String, in document: Document) {
        guard path.lowercased().hasSuffix(".swift"),
            let initial = document.drafts?[path] ?? document.sources[path]
        else { return }
        edits[path] = text.utf8.elementsEqual(initial.utf8) ? nil : text
        if text.utf8.elementsEqual((saved[path] ?? initial).utf8) {
            unsaved.remove(path)
        } else {
            unsaved.insert(path)
        }
    }

    public mutating func markSaved() {
        saved = edits
        unsaved.removeAll()
    }

    public func apply(to document: inout Document) {
        for (path, text) in edits {
            document.storeDraft(text, for: path)
        }
    }
}

extension Document {
    /// A draft-only path remains present even when the buffer is empty.
    public mutating func storeDraft(_ text: String, for path: String, defaultSource: String? = nil) {
        let implicitSource = drafts?[path] == nil ? defaultSource : nil
        if let source = sources[path] ?? implicitSource, text.utf8.elementsEqual(source.utf8) {
            drafts?[path] = nil
            if drafts?.isEmpty == true { drafts = nil }
        } else {
            if drafts == nil { drafts = [:] }
            drafts?[path] = text
        }
    }
}
