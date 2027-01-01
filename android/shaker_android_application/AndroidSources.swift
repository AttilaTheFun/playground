import Foundation

/// Android has a single editor process. Keep each checked edit on the main
/// actor through the atomic write. Project-supplied paths are metadata only.
struct AndroidSources: Sendable {
    let root: URL

    var sources: BrowserSources {
        BrowserSources(
            create: { id, files in try create(id, files) },
            readMany: { id, slots in try slots.map { try read(id, $0) } },
            replace: { id, slot, expected, value in
                try replace(id, slot, [slot: expected], value)
            },
            replaceChecked: { id, slot, revision, value in
                if let paths = try publishedPaths(id), paths.count != revision.count { return false }
                return try replace(id, slot, revision.expected, value)
            },
            remove: { id in
                // The shared store deletes this folder after the receipt is updated.
                if let index = try receipt(), index != "removed",
                   try decode(index).id == id {
                    try Data("removed".utf8).write(to: receiptURL, options: .atomic)
                }
            },
            publishedPaths: { id in try publishedPaths(id) },
            publish: { id, change in try publish(id, change) })
    }

    private func publishedPaths(_ id: String) throws -> [String]? {
        let url = try directory(id).appendingPathComponent("members.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
    }

    private func publish(_ id: String, _ change: BrowserPublication) throws -> Bool {
        let folder = try directory(id)
        let paths = try publishedPaths(id) ?? JSONDecoder().decode(
            [String].self, from: Data(contentsOf: folder.appendingPathComponent("paths.json")))
        guard !change.values.isEmpty, paths.count + change.values.count == change.paths.count,
              change.paths.starts(with: paths) else { return false }
        if let slot = change.slot {
            guard paths.indices.contains(slot), change.expected[slot] != nil, change.source != nil else { return false }
        }
        for (index, expected) in change.expected {
            guard try read(id, index).utf8.elementsEqual(expected.utf8) else { return false }
        }
        // An interrupted save can leave an unpublished slot or an unused
        // resource, never a recipe referencing a file that doesn't exist.
        // Only a slot beyond the authoritative index may be reused.
        for (offset, value) in change.values.enumerated() {
            try Data(value.utf8).write(to: file(id, paths.count + offset), options: .atomic)
        }
        try JSONEncoder().encode(change.paths).write(to: folder.appendingPathComponent("members.json"), options: .atomic)
        if let slot = change.slot, let source = change.source {
            try Data(source.utf8).write(to: file(id, slot), options: .atomic)
        }
        return true
    }

    private var receiptURL: URL { root.appendingPathComponent("examples-receipt.json") }

    private func receipt() throws -> String? {
        guard FileManager.default.fileExists(atPath: receiptURL.path) else { return nil }
        return try String(contentsOf: receiptURL, encoding: .utf8)
    }

    private func decode(_ index: String) throws -> BrowserPackage.Receipt {
        try JSONDecoder().decode(BrowserPackage.Receipt.self, from: Data(index.utf8))
    }

    /// Publish the receipt last. A failed or interrupted install cannot
    /// displace an edited copy, and explicit deletion survives relaunch.
    @MainActor
    func examples(reusing current: BrowserFolder?, restoring: Bool,
                  archive: () async throws -> Data) async throws -> BrowserFolder? {
        try await BrowserPackage.install(in: root, sources: sources, reusing: current,
                                         restoring: restoring, archive: archive) { index, text, restore in
            if let saved = try receipt(), saved != "removed" || !restore { return saved }
            guard !index.isEmpty else { return "" }
            let candidate = try decode(index)
            let files = try JSONDecoder().decode([String].self, from: Data(text.utf8))
            guard candidate.paths.count == files.count else { throw BrowserSelection.Failure.invalid }
            let folder = try directory(candidate.id)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            do {
                try create(candidate.id, files)
                try Data(index.utf8).write(to: receiptURL, options: .atomic)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
            return index
        }
    }

    private func directory(_ id: String) throws -> URL {
        guard id.hasPrefix("folder-"), UUID(uuidString: String(id.dropFirst(7))) != nil
        else { throw BrowserSelection.Failure.invalid }
        return root.appendingPathComponent(id, isDirectory: true)
    }

    private func file(_ id: String, _ slot: Int) throws -> URL {
        guard (0..<2_048).contains(slot) else { throw BrowserSelection.Failure.invalid }
        return try directory(id).appendingPathComponent("source-\(slot)")
    }

    private func read(_ id: String, _ slot: Int) throws -> String {
        try String(contentsOf: file(id, slot), encoding: .utf8)
    }

    private func create(_ id: String, _ files: [String]) throws {
        for (slot, value) in files.enumerated() {
            try Data(value.utf8).write(to: file(id, slot), options: .withoutOverwriting)
        }
    }

    private func replace(_ id: String, _ slot: Int, _ snapshot: [Int: String], _ value: String) throws -> Bool {
        guard snapshot[slot] != nil else { return false }
        for (index, expected) in snapshot {
            guard try read(id, index).utf8.elementsEqual(expected.utf8) else { return false }
        }
        try Data(value.utf8).write(to: file(id, slot), options: .atomic)
        return true
    }
}
