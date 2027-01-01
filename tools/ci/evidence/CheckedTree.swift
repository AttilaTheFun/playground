import Foundation

/// Only Git object names and the digest of the runner image manifest cross
/// between jobs. The release never downloads or opens a PR artifact.
struct CheckedTree {
    static let path = ".github/workflows/build.yml"
    static let prefix = "checked-v1-"
    let commit: String
    let tree: String
    let workflow: String
    let image: String

    static func hash(_ text: String, bytes: Int = 20) -> Bool {
        text.utf8.count == bytes * 2 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    init(commit: String, tree: String, workflow: String, image: String) throws {
        guard Self.hash(commit), Self.hash(tree), Self.hash(workflow), Self.hash(image, bytes: 32) else {
            throw Mismatch.identity
        }
        self.commit = commit
        self.tree = tree
        self.workflow = workflow
        self.image = image
    }

    // Fixed-width decimal IDs keep attempt 1 distinct from attempt 10.
    static func label(run: Int, attempt: Int) throws -> String {
        guard run > 0, attempt > 0 else { throw Mismatch.identity }
        func padded(_ id: Int) -> String {
            String(repeating: "0", count: 19 - String(id).count) + String(id)
        }
        return prefix + padded(run) + "-" + padded(attempt) + "-"
    }

    func name(run: Int, attempt: Int) throws -> String {
        try Self.label(run: run, attempt: attempt) + [commit, tree, workflow, image].joined(separator: "-")
    }

    func checkout(in name: String, run: Int, attempt: Int) throws -> String {
        let prefix = try Self.label(run: run, attempt: attempt)
        guard name.utf8.count == 238, name.hasPrefix(prefix) else { throw Mismatch.receipt }
        let sha = String(name.dropFirst(prefix.count).prefix(40))
        guard Self.hash(sha), name.utf8.elementsEqual((prefix + sha + "-" + tree + "-" + workflow + "-" + image).utf8) else {
            throw Mismatch.receipt
        }
        return sha
    }
}

enum Mismatch: String, Error {
    case identity, association, workflow, run, job, receipt, merge, request
}
