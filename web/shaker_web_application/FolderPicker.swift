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
    func compileStandalone(source: String) async throws -> String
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
        let folder = try await BrowserFolder.copy(selection, in: ShakerFiles.root) { index in
            let bytes = try await picker.read(index: Int32(index))
            guard let data = Data(base64Encoded: bytes) else { throw BrowserSelection.Failure.encoding }
            return data
        }
        return (folder, selection.title)
    }
}
