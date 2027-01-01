#if canImport(ShakerMedia)
import Foundation
import ShakerMedia

/// One editor owns a sequence of undoable edits. Only immutable values go
/// to a worker. A host checks the source revision again at publication.
@MainActor final class DeckCommit {
    enum Failure: LocalizedError {
        case changed, resources
        var errorDescription: String? {
            switch self {
            case .changed: "This presentation changed. Cancel and try again with the latest slides."
            case .resources: "Add a Resources folder to the target before importing pictures."
            }
        }
    }

    struct Host {
        let revision: @MainActor () -> String?
        let publish: @MainActor (Deck) async throws -> Void
    }

    private struct Request {
        let position: Deck.Selection?
        let edit: (Deck) throws -> Deck.Edit
    }
    private var requests = [Request]()
    private var formatting: Deck.Selection?

    func enqueue(_ edit: Deck.Edit, original: Deck? = nil, at position: Deck.Selection? = nil) {
        formatting = nil
        requests.append(Request(position: position) { current in
            // A complete replacement (text, drag, import) belongs only to
            // its starting model. Relative actions follow the prior result.
            guard original == nil || current == original else { throw Failure.changed }
            return edit
        })
    }

    /// For rapid changes to the same object, apply each property to the
    /// preceding result. Never carry a mutation across a structural edit.
    func format(_ update: @escaping (inout SlideElement) -> Void, in original: Deck, at position: Deck.Selection) {
        let continuing = formatting == position
        formatting = position
        requests.append(Request(position: position) { current in
            guard continuing || current == original, position.clamped(to: current) == position,
                  let i = position.element else { throw Failure.changed }
            var value = current.slides[position.slide].elements[i]
            update(&value)
            return .replace(value)
        })
    }

    func drain(from start: Deck, at initial: Deck.Selection, revision: String?, host: Host?,
               current: () -> Deck, write: (Deck) -> Void, didCommit: (Deck.Selection) -> Void) async throws {
        defer { requests.removeAll(); formatting = nil }
        var original = start
        var position = initial
        var expected = revision
        while !requests.isEmpty {
            try Task.checkCancellation()
            let action = requests.removeFirst()
            guard current() == original, host == nil || (expected != nil && host?.revision() == expected)
            else { throw Failure.changed }
            let edit = try action.edit(original)
            let before = original
            let at = action.position ?? position
            let standalone = host == nil
            let next = try await officeFileWork {
                let next = try before.applying(edit, at: at)
                if standalone, next.deck != before {
                    // App hosts serialize once using the actual resource
                    // folder. A plain binding still needs a source-size check.
                    let stored = next.deck.hasNewPictures
                        ? try next.deck.storingPictures(in: "Resources/Slides").deck : next.deck
                    try Task.checkCancellation()
                    _ = try stored.swiftSource()
                }
                return next
            }
            try Task.checkCancellation()
            guard current() == original, host?.revision() == expected else { throw Failure.changed }
            if next.deck != original {
                if let host { try await host.publish(next.deck) }
                else { write(next.deck) }
                try Task.checkCancellation()
                expected = host?.revision()
                original = current()
            }
            position = next.selection
            didCommit(position)
        }
    }
}
#endif
