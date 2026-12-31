import Foundation

/// A Run request for Orbit's linked game. Every Swift file in the editor
/// must be accounted for, even if the manifest doesn't list it as a source.
@MainActor
struct BrowserOrbit {
    let fragment: String
    private let folderID: String
    private let paths: [String]
    private let revision: UUID
    private let inputs: [String]

    private static func prepare(_ files: [String: String]) throws -> (BrowserSelection, [String]) {
        let swift = Array(files.filter { $0.key.hasSuffix(".swift") })
        let selection = try BrowserSelection(swift.map {
            .init(path: "Orbit/" + $0.key, size: $0.value.utf8.count)
        })
        guard selection.sources.count == swift.count else { throw BrowserSelection.Failure.invalid }
        return (selection, swift.map { $0.value })
    }

    static func copy(_ files: [String: String], in root: URL, sources: BrowserSources) async throws -> BrowserFolder {
        let (selection, text) = try prepare(files)
        return try await BrowserFolder.copy(selection, in: root, sources: sources, initialFile: FlightRemix.path) {
            Data(text[$0].utf8)
        }
    }

    struct Starter: Codable {
        let id: String
        let paths: [String]
    }

    /// Only Open Orbit uses the shared starter. A link, ZIP or New
    /// action always gets a fresh copy, regardless of the project name.
    static func openStarter(in root: URL, sources: BrowserSources,
                            reusing current: BrowserFolder? = nil,
                            catalog: () async throws -> [String: String],
                            resolve: (Starter?, [String]) async throws -> Starter?) async throws -> BrowserFolder {
        var starter = try await resolve(nil, [])
        if starter == nil {
            let files = try OrbitDocument.sources(catalog: await catalog(), remix: nil)
            let (selection, text) = try prepare(files)
            let paths = selection.sources.map(\.path)
            guard paths.contains(FlightRemix.path), text.allSatisfy({ !$0.utf8.contains(0) }) else {
                throw BrowserSelection.Failure.invalid
            }
            let candidate = Starter(id: "folder-" + UUID().uuidString, paths: paths)
            starter = try await resolve(candidate, selection.sources.map { text[$0.index] })
        }
        guard let starter else { throw BrowserSelection.Failure.storage }
        // The shared ID can change after a peer deletes and recreates Orbit.
        // Keep this tab's editor and any unsaved draft when it still matches.
        if let current, current.isOrbitStarter, current.id == starter.id { return current }
        return try BrowserFolder.orbitStarter(id: starter.id, paths: starter.paths, initialFile: FlightRemix.path,
                                              in: root, sources: sources)
    }

    /// Decide whether to fetch the catalog. The product name alone could
    /// belong to an unrelated project. Only the full comparison permits Run.
    static func matches(_ action: BrowserProgram.Action, in folder: BrowserFolder) -> Bool {
        guard action == .product("Orbit"), folder.product == "Orbit", let package = folder.package,
              package.products.count == 1, package.targets.count == 1, package.dependencies.count == 1,
              package.executableTargets["Orbit"] == "Orbit", let target = package.targets["Orbit"],
              target.path == "Orbit", target.sources == nil, target.exclude.isEmpty, target.resources.isEmpty,
              target.productsByPackage["shaker"] == ["ShakerWorld", "ShakerGeometry", "ShakerScene"]
        else { return false }
        return ["Orbit/OrbitApp.swift", "Orbit/SolarSystem.swift", FlightRemix.path, OrbitOpeningSettings.path]
            .allSatisfy(folder.paths.contains)
    }

    init(in folder: BrowserFolder, catalog: [String: String]) async throws {
        guard folder.saved, let text = folder.text else {
            throw BrowserProgram.Issue(folder.error ?? "Wait for the file to finish saving and run Orbit again.")
        }
        guard Self.matches(.product("Orbit"), in: folder), let manifest = folder.manifest,
              let root = folder.paths.firstIndex(of: "Package.swift") else { throw BrowserProgram.Issue.changed }
        folderID = folder.id
        paths = folder.paths
        revision = folder.revision
        inputs = try await Self.snapshot(folder)
        guard folder.revision == revision, folder.saved,
              inputs[folder.selected].utf8.elementsEqual(text.utf8), inputs[root].utf8.elementsEqual(manifest.utf8)
        else { throw BrowserProgram.Issue.changed }

        let files = Dictionary(uniqueKeysWithValues: zip(folder.paths, inputs))
        let remix: FlightRemix
        do { remix = try OrbitDocument.remix(catalog: catalog, sources: files) }
        catch {
            let message = (error as? LocalizedError)?.errorDescription
            throw BrowserProgram.Issue(message ?? "Reopen the original Orbit Swift ZIP and try again.")
        }
        // A stock launch skips the remix prompt only for byte-identical
        // inputs. A generated empty settings list can still be a changed file.
        if [FlightRemix.path, OrbitOpeningSettings.path].allSatisfy({ path in
            guard let source = files[path], let original = catalog[path] else { return false }
            return source.utf8.elementsEqual(original.utf8)
        }) {
            fragment = ""
        } else {
            guard let link = remix.fragment() else {
                throw BrowserProgram.Issue("Shorten Gravity.swift or remove some inspector changes to run Orbit.")
            }
            fragment = link
        }
    }

    func isCurrent(in folder: BrowserFolder) -> Bool { folder.revision == revision && folder.saved }

    func validate(in folder: BrowserFolder) async throws {
        guard isCurrent(in: folder) else { throw BrowserProgram.Issue.changed }
        let current = try await Self.snapshot(folder)
        guard isCurrent(in: folder), inputs.elementsEqual(current, by: { $0.utf8.elementsEqual($1.utf8) })
        else { throw BrowserProgram.Issue.changed }
    }

    /// A live edit may replace only Gravity.swift. The caller's revision
    /// identifies the edit, while every other input still belongs to Run.
    func gravity(in folder: BrowserFolder, revision: UUID) async throws -> String {
        func selectedSource() throws -> String {
            guard folder.id == folderID, folder.saved, folder.revision == revision,
                  folder.path == FlightRemix.path, let text = folder.text,
                  paths.elementsEqual(folder.paths, by: { $0.utf8.elementsEqual($1.utf8) }),
                  Self.matches(.product("Orbit"), in: folder), let root = paths.firstIndex(of: "Package.swift"),
                  folder.manifest?.utf8.elementsEqual(inputs[root].utf8) == true
            else { throw BrowserProgram.Issue.changed }
            return text
        }

        let text = try selectedSource()
        guard !text.isEmpty, text.utf8.count <= FlightRemix.maxSize, !text.utf8.contains(0) else {
            throw BrowserProgram.Issue("Gravity.swift must contain 1 to \(FlightRemix.maxSize) UTF-8 bytes and no null characters.")
        }
        let current = try await Self.snapshot(folder)
        guard try selectedSource().utf8.elementsEqual(text.utf8) else { throw BrowserProgram.Issue.changed }
        for slot in paths.indices {
            let expected = slot == folder.selected ? text : inputs[slot]
            guard current[slot].utf8.elementsEqual(expected.utf8) else { throw BrowserProgram.Issue.changed }
        }
        return text
    }

    private static func snapshot(_ folder: BrowserFolder) async throws -> [String] {
        do { return try await folder.read(Array(folder.paths.indices)) }
        catch { throw BrowserProgram.Issue("Couldn’t read all Orbit files. Reopen the browser copy and try again.") }
    }
}
