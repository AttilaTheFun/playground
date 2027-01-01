import Foundation

/// A Swift ZIP uses the same validated archive as the native app. The
/// editor retains non-source files as opaque bytes for the next export.
struct BrowserPackage {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }
    static let invalid = Failure("Choose a Swift ZIP saved by Shaker containing Package.swift. Hidden files and generated folders cannot be imported.")
    static let byteLimit = 26 * 1024 * 1024
    private let selection: BrowserSelection
    private let files: [Data]
    let summary: PackageSummary?
    var title: String { summary?.name ?? "Swift Package" }

    init(_ archive: Data) throws {
        guard archive.count <= Self.byteLimit, let entries = try? ProjectArchive.files(in: archive) else { throw Self.invalid }
        try self.init(files: entries)
    }

    init(files entries: [String: Data]) throws {
        guard let manifest = entries["Package.swift"] else { throw Self.invalid }
        let ordered = entries.sorted { $0.key < $1.key }
        selection = try BrowserSelection(ordered.map { .init(path: "Project/" + $0.key, size: $0.value.count) },
                                         archive: true)
        guard selection.sources.count == ordered.count else { throw Self.invalid }
        files = ordered.map(\.value)
        summary = PackageSummary(source: manifest)
    }

    @MainActor
    func copy(in root: URL, sources: BrowserSources, initialFile: String? = nil) async throws -> BrowserFolder {
        try await BrowserFolder.copy(selection, in: root, sources: sources, initialFile: initialFile) { files[$0] }
    }

    @MainActor
    static func archive(_ folder: BrowserFolder, omitting original: ProjectMediaImport? = nil) async throws -> Data {
        guard !folder.writingContent else { throw ProjectExportError.changed }
        let reviewed = folder.revision
        try await folder.syncPaths()
        guard folder.saved, folder.paths.contains("Package.swift") else { throw ProjectExportError.changed }
        let revision = folder.revision
        let values = try await folder.read(Array(folder.paths.indices))
        try await folder.syncPaths()
        guard !folder.writingContent, folder.saved, revision == folder.revision,
              folder.text?.utf8.elementsEqual(values[folder.selected].utf8) == true else { throw ProjectExportError.changed }
        var files = [String: Data]()
        for (path, text) in zip(folder.paths, values) {
            if BrowserSelection.isResource(path) {
                guard let bytes = Data(base64Encoded: text) else { throw ProjectExportError.changed }
                files[path] = bytes
            } else {
                files[path] = Data(text.utf8)
            }
        }
        if let original {
            // IndexedDB slots are shared across tabs and needed by Undo.
            // Exclude the checked original from this exported copy only.
            guard reviewed == revision, original == folder.unusedImport,
                  let owner = folder.text, let bytes = files[original.path]
            else { throw ProjectMediaImport.Issue.changed }
            try original.check(sources: files.filter { $0.key.lowercased().hasSuffix(".swift") },
                               resources: Set(files.keys.filter { !$0.lowercased().hasSuffix(".swift") }),
                               owner: owner, saved: bytes)
            files.removeValue(forKey: original.path)
        }
        _ = try BrowserSelection(files.map { .init(path: "Project/" + $0.key, size: $0.value.count) }, archive: true)
        return try ProjectExport.zip(files)
    }

    struct Receipt: Codable {
        let id: String
        let paths: [String]
    }

    /// Metadata can be lost when a tab closes before home syncs. The
    /// IndexedDB receipt and the sources share a single transaction.
    @MainActor
    static func install(in root: URL, sources: BrowserSources, reusing current: BrowserFolder?,
                        restoring: Bool, archive: () async throws -> Data,
                        resolve: (String, String, Bool) async throws -> String) async throws -> BrowserFolder? {
        var receipt = try await resolve("", "", restoring)
        if receipt.isEmpty {
            let package = try BrowserPackage(await archive())
            let candidate = Receipt(id: "folder-" + UUID().uuidString, paths: package.selection.sources.map(\.path))
            let values = try package.selection.sources.map { file in
                try file.storedValue(package.files[file.index])
            }
            let index = String(decoding: try JSONEncoder().encode(candidate), as: UTF8.self)
            let text = String(decoding: try JSONEncoder().encode(values), as: UTF8.self)
            receipt = try await resolve(index, text, restoring)
        }
        if receipt == "removed" { return nil }
        let saved = try JSONDecoder().decode(Receipt.self, from: Data(receipt.utf8))
        if let current, current.id == saved.id, current.paths == saved.paths { return current }
        return try BrowserFolder.examplesCopy(id: saved.id, paths: saved.paths, initialFile: "Package.swift",
                                              in: root, sources: sources)
    }
}
