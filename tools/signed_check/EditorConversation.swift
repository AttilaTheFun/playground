import Foundation

/// The normal Settings controls change the grant between these two conversations.
/// Check the bytes in the disposable project's App.swift after each batch.
/// Every helper uses the advertised editor and discovers its own revisions.
struct EditorConversation {
    typealias Call = StandardIO.Call
    private typealias Object = StandardIO.Object
    let source: String
    let send: (Data) throws -> Result
    let saved: (String) throws -> Void

    private func batch(_ initial: String, preview: Bool, _ calls: [Call] = []) throws -> [Object] {
        let pages = try StandardIO.connected(send(StandardIO.input(calls)), source: initial, preview: preview, calls: calls)
        var expected = initial
        for call in calls where call.name == "replace_source" && call.expected == .success {
            guard let text = call.arguments["source"] as? String else { throw Failure("Missing test edit") }
            expected = text
        }
        try saved(expected)
        return pages
    }

    private func revision(_ page: Object, matching source: String? = nil) throws -> String {
        guard page["file"] as? String == "App.swift", let revision = page["revision"] as? String, !revision.isEmpty,
              source == nil || page["source"] as? String == source else { throw Failure("Wrong document or revision") }
        return revision
    }

    private func replace(_ revision: String, with source: String, _ result: Call.Outcome = .success) -> Call {
        Call("replace_source", ["revision": revision, "source": source], result)
    }

    /// A syntactically valid run must be absent under the narrower grant.
    /// Restore the original, so changing the grant never runs a pending edit.
    func editing() throws -> String {
        let original = try revision(batch(source, preview: false)[0])
        let edited = try batch(source, preview: false, [
            Call("run", ["revision": original], .unavailable),
            replace(original, with: StandardIO.counter),
            replace(original, with: "stale", .rejected),
            Call("inspect"),
        ])
        let counter = try revision(edited[2])
        guard counter != original, try revision(edited[4], matching: StandardIO.counter) == counter else {
            throw Failure("Editing-only MCP did not apply exactly one change")
        }
        let restored = try batch(StandardIO.counter, preview: false, [replace(counter, with: source), Call("inspect")])
        return try revision(restored[2], matching: source)
    }

    private func tap(_ page: Object, revision: String, count: Int) throws -> Call {
        guard page["revision"] as? String == revision, let token = page["preview"] as? String, !token.isEmpty,
              let screen = page["screen"] as? Object, let state = screen["state"] as? Object,
              state["count"] as? Int == count, screen["labels"] as? [String] == ["Tapped \(count) times"],
              let buttons = screen["buttons"] as? [Object], buttons.count == 1, buttons[0]["label"] as? String == "Tap me",
              let id = buttons[0]["id"] as? String, !id.isEmpty else {
            throw Failure("Unexpected FTLS Counter preview after \(count) taps")
        }
        return Call("tap", ["preview": token, "id": id])
    }

    func preview(refusing previous: String) throws {
        let current = try batch(source, preview: true, [replace(previous, with: "old grant", .rejected), Call("inspect")])
        let original = try revision(current[2], matching: source)
        guard original != previous else { throw Failure("Editor reused the previous grant") }
        let changed = try batch(source, preview: true, [replace(original, with: StandardIO.counter)])
        let counter = try revision(changed[1])
        let running = try batch(StandardIO.counter, preview: true, [Call("run", ["revision": counter])])
        let first = try tap(running[1], revision: counter, count: 0)
        let broken = "import SwiftUI\nfunc broken("
        let edited = try batch(StandardIO.counter, preview: true, [
            first, Call("tap", first.arguments, .rejected), replace(counter, with: broken),
        ])
        let second = try tap(edited[1], revision: counter, count: 1)
        let invalid = try revision(edited[3])
        let final = try batch(broken, preview: true, [
            Call("run", ["revision": invalid], .rejected), second, replace(invalid, with: source), Call("inspect"),
        ])
        _ = try tap(final[2], revision: counter, count: 2)
        _ = try revision(final[4], matching: source)
    }
}
