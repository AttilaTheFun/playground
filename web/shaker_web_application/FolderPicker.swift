import Foundation
import IsomerFFI

@ExportedEnum
public enum BrowserProjectKey: String { case projectHost }

/// Only Shaker gets this service. A project run never receives the picker
/// or any handles to the selected files.
@ExportedInterface(namespace: "shaker_web")
public protocol BrowserProjectService {
    func choose() -> Bool
    func chooseOrbitZIP() -> Bool
    func hasOrbit() -> Bool
    func takeOrbitLink() -> String
    func orbitSources() async throws -> String
    func orbitStarter(index: String, text: String) async throws -> String
    func runOrbit(folder: String, fragment: String, session: String) -> Bool
    func reviseOrbit(session: String, revision: String, source: String) -> Bool
    func orbitStatus(session: String) async throws -> String
    func stopOrbit(session: String) -> Bool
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

    static func collect(_ picker: any BrowserProjectService, archive: Bool = false) async throws -> (BrowserFolder, String)? {
        defer { picker.releaseSelection() }
        let result = try await picker.listing()
        guard !result.isEmpty else { return nil }
        let entries = try JSONDecoder().decode([BrowserSelection.Entry].self, from: Data(result.utf8))
        if archive {
            guard entries.count == 1, let entry = entries.first else { throw OrbitSourceArchive.Failure.invalid }
            guard (0...OrbitSourceArchive.byteLimit).contains(entry.size) else {
                throw OrbitSourceArchive.Failure.tooLarge
            }
            let data = try await picker.read(index: 0)
            guard let bytes = Data(base64Encoded: data), bytes.count == entry.size else {
                throw OrbitSourceArchive.Failure.invalid
            }
            let files = try OrbitSourceArchive.read(bytes)
            let folder = try await BrowserOrbit.copy(files, in: ShakerFiles.root, sources: .browser)
            return (folder, "Orbit")
        }
        let selection = try BrowserSelection(entries)
        let folder = try await BrowserFolder.copy(selection, in: ShakerFiles.root, sources: .browser) { index in
            let bytes = try await picker.read(index: Int32(index))
            guard let data = Data(base64Encoded: bytes) else { throw BrowserSelection.Failure.encoding }
            return data
        }
        return (folder, selection.title)
    }

    /// A cold launch and ordinary packages do not load the game or its sources.
    static func orbitCatalog() async throws -> [String: String] {
        guard let service, service.hasOrbit() else {
            throw BrowserProgram.Issue("This copy of Shaker doesn’t include Orbit. Open the package on the full Shaker site or build it with SwiftPM.")
        }
        guard let text = try? await service.orbitSources(), !text.isEmpty,
              text.utf8.count <= 8 * 1024 * 1024,
              let catalog = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else {
            throw BrowserProgram.Issue("Orbit’s sources couldn’t load. Check your connection and try again.")
        }
        return catalog
    }

    static func openOrbit(reusing current: BrowserFolder?) async throws -> BrowserFolder {
        guard let service else { throw BrowserSelection.Failure.storage }
        return try await BrowserOrbit.openStarter(in: ShakerFiles.root, sources: .browser,
                                                  reusing: current, catalog: orbitCatalog) { candidate, files in
            do {
                let index = try candidate.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
                let text = String(decoding: try JSONEncoder().encode(files), as: UTF8.self)
                let saved = try await service.orbitStarter(index: index ?? "", text: text)
                if saved.isEmpty { return nil }
                return try JSONDecoder().decode(BrowserOrbit.Starter.self, from: Data(saved.utf8))
            } catch { throw BrowserSelection.Failure.storage }
        }
    }

    static func copyOrbit(link: String?) async throws -> BrowserFolder {
        var remix: FlightRemix?
        if let link {
            guard let value = FlightRemix.read(link) else {
                throw BrowserProgram.Issue("This Orbit link is incomplete. Copy it again from the game.")
            }
            remix = value
        }
        let files = try OrbitDocument.sources(catalog: await orbitCatalog(), remix: remix)
        return try await BrowserOrbit.copy(files, in: ShakerFiles.root, sources: .browser)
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
