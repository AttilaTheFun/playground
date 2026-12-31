import Foundation
import IsomerFFI

@ExportedEnum
public enum BrowserProjectKey: String { case projectHost }

/// Only Shaker gets this service. A project run never receives the picker
/// or any handles to the selected files.
@ExportedInterface(namespace: "shaker_web")
public protocol BrowserProjectService {
    func choose() -> Bool
    func listing() async throws -> String
    func read(index: Int32) async throws -> String
    func releaseSelection()
    func revealFile(folder: String, slot: Int32, compact: Bool)
    func createSources(folder: String, text: String) async throws
    func readSources(folder: String, slots: String) async throws -> String
    func replaceSource(folder: String, slot: Int32, expected: String, source: String) async throws -> Bool
    func removeSources(folder: String) async throws
    func downloadSource(name: String, text: String)
    func compileStandalone(source: String) async throws -> String
    func compileTarget(sources: String) async throws -> String
}

@MainActor
enum BrowserProjectHost {
    static let service: (any BrowserProjectService)? = {
        (dependencies[BrowserProjectKey.projectHost] as? () -> any BrowserProjectService)?()
            ?? dependencies[BrowserProjectKey.projectHost] as? any BrowserProjectService
    }()

    static func collect(_ picker: any BrowserProjectService) async throws -> (BrowserFolder, String)? {
        defer { picker.releaseSelection() }
        let result = try await picker.listing()
        guard !result.isEmpty else { return nil }
        let entries = try JSONDecoder().decode([BrowserSelection.Entry].self, from: Data(result.utf8))
        let selection = try BrowserSelection(entries)
        let folder = try await BrowserFolder.copy(selection, in: ShakerFiles.root, sources: .browser) { index in
            let bytes = try await picker.read(index: Int32(index))
            guard let data = Data(base64Encoded: bytes) else { throw BrowserSelection.Failure.encoding }
            return data
        }
        return (folder, selection.title)
    }
}

extension BrowserSources {
    @MainActor
    private static func host() throws -> any BrowserProjectService {
        guard let service = BrowserProjectHost.service else { throw BrowserSelection.Failure.storage }
        return service
    }

    static let browser = BrowserSources(
        create: { folder, files in
            let json = try JSONEncoder().encode(files)
            try await host().createSources(folder: folder, text: String(decoding: json, as: UTF8.self))
        },
        readMany: { folder, slots in
            let json = try JSONEncoder().encode(slots)
            let values = try await host().readSources(folder: folder, slots: String(decoding: json, as: UTF8.self))
            return try JSONDecoder().decode([String].self, from: Data(values.utf8))
        },
        replace: { folder, slot, expected, text in
            try await host().replaceSource(folder: folder, slot: Int32(slot), expected: expected, source: text)
        },
        remove: { folder in try await host().removeSources(folder: folder) }
    )
}
