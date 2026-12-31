import Foundation
import Testing

private let orbitManifest = """
// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Examples",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.executable(name: "Orbit", targets: ["Orbit"])],
    dependencies: [.package(url: "https://github.com/AttilaTheFun/shaker.git", exact: "0.73.1")],
    targets: [.executableTarget(name: "Orbit", dependencies: [
        .product(name: "ShakerWorld", package: "shaker"),
        .product(name: "ShakerGeometry", package: "shaker"),
        .product(name: "ShakerScene", package: "shaker"),
    ], path: "Orbit")]
)
"""

private let solar = "Orbit/SolarSystem.swift"
private let catalog = [
    "Package.swift": orbitManifest,
    "LICENSE": "Copyright",
    "OrbitCredits.txt": "Credits",
    "Orbit/OrbitApp.swift": "import SwiftUI\n@main struct OrbitApp: App {}",
    solar: "// Café\nstruct SolarSystem {}",
    FlightRemix.path: "// Café\nfunc gravityV1() -> Float { 0 }\n",
    OrbitOpeningSettings.path: "enum OpeningSettings { static let changes: [FlightTuning] = [] }",
]

@MainActor @Test func openOrbitReusesTheStarterWithoutAdoptingOtherCopiesOrRefreshingEdits() async throws {
    try await withFolder { root, storage in
        let other = try await BrowserOrbit.copy(catalog, in: root, sources: storage)
        try other.register(named: "Orbit")
        var index: BrowserOrbit.Starter?
        let first = try await BrowserOrbit.openStarter(in: root, sources: storage, catalog: { catalog }) { proposal, files in
            guard let proposal else { return nil }
            try await storage.create(proposal.id, files)
            index = proposal
            return proposal
        }
        #expect(first.id != other.id && first.isOrbitStarter && !other.isOrbitStarter)
        #expect(first.path == FlightRemix.path)
        try first.register(named: "Orbit (Example)")
        #expect(await first.select(first.selected))
        let stock = try await BrowserOrbit(in: first, catalog: catalog)
        #expect(stock.fragment.isEmpty)
        let edit = "// My saved boost\n" + (try #require(first.text))
        first.edit(edit, slot: first.selected)
        #expect(await first.retry())

        let restored = BrowserFolder.registered(in: root, sources: storage).filter { $0.folder.isOrbitStarter }
        #expect(restored.map { $0.folder.id } == [first.id])

        // A second tab lacks the receipt. Even if the catalog has changed
        // since installation, use the winning tab's paths and edited bytes.
        let second = root.appendingPathComponent("second")
        let reopened = try await BrowserOrbit.openStarter(in: second, sources: storage, catalog: {
            Issue.record("Reopening Orbit requested the catalog")
            return [:]
        }) { _, _ in index }
        #expect(reopened.id == first.id && reopened.paths == first.paths)
        #expect(await reopened.select(reopened.selected))
        #expect(reopened.text == edit)
        #expect(await other.select(other.selected))
        #expect(other.text == catalog[FlightRemix.path])

        // An explicit reopen must not replace a conflicted editor with
        // freshly read text when the starter is still the same copy.
        reopened.edit("// Peer", slot: reopened.selected)
        #expect(await reopened.retry())
        first.edit("// Draft", slot: first.selected)
        #expect(await first.retry() == false)
        let same = try await BrowserOrbit.openStarter(in: root, sources: storage, reusing: first,
                                                       catalog: { catalog }) { _, _ in index }
        #expect(same === first && same.conflict && same.text == "// Draft")
        #expect(try await storage.read(first.id, first.selected) == "// Peer")
    }
}

@MainActor @Test func browserOrbitOpensGravityAndCarriesSavedChangesIntoRun() async throws {
    try await withFolder { root, storage in
        let folder = try await BrowserOrbit.copy(catalog, in: root, sources: storage)
        #expect(folder.paths == catalog.keys.filter { $0.hasSuffix(".swift") }.sorted())
        #expect(folder.path == FlightRemix.path)
        #expect(await folder.select(folder.selected))
        #expect(folder.text == catalog[FlightRemix.path])
        #expect(BrowserOrbit.matches(.product("Orbit"), in: folder))
        #expect(!BrowserOrbit.matches(.file, in: folder))
        #expect(!BrowserOrbit.matches(.preview(0), in: folder))
        #expect(!BrowserOrbit.matches(.product("Other"), in: folder))

        let stock = try await BrowserOrbit(in: folder, catalog: catalog)
        #expect(stock.fragment.isEmpty)
        try await stock.validate(in: folder)
        let edit = "// Cafe\u{301}\nfunc gravityV1() -> Float { 0 }\n"
        folder.edit(edit, slot: folder.selected)
        #expect(!stock.isCurrent(in: folder))
        #expect(await folder.retry())
        await #expect(throws: BrowserProgram.Issue.self) { try await stock.validate(in: folder) }
        let run = try await BrowserOrbit(in: folder, catalog: catalog)
        let link = try #require(FlightRemix.read(run.fragment))
        #expect(link.source.utf8.elementsEqual(edit.utf8))
        try await run.validate(in: folder)

        let original = try #require(catalog[FlightRemix.path])
        let tuning = FlightRemix(source: original, tuning: [.init(property: .gravity, value: 4.25, planet: .frost)])
        let files = try OrbitDocument.sources(catalog: catalog, remix: tuning)
        let copy = try await BrowserOrbit.copy(files, in: root, sources: storage)
        #expect(copy.id != folder.id)
        #expect(await copy.select(copy.selected))
        let other = try await BrowserOrbit(in: copy, catalog: catalog)
        #expect(FlightRemix.read(other.fragment) == tuning)
        #expect(!run.isCurrent(in: copy))
        let world = try #require(folder.paths.firstIndex(of: solar))
        #expect(await folder.select(world))
        #expect(!run.isCurrent(in: folder))
    }
}

@MainActor @Test func browserOrbitRunAndLivePreviewAcceptTheExactNativeManifest() async throws {
    try await withFolder { root, storage in
        let native = orbitManifest.replacingOccurrences(of: #""Examples""#, with: #""Orbit""#)
        var files = catalog
        files["Package.swift"] = native
        let entries = Array(files)
        let selection = try BrowserSelection(entries.map {
            .init(path: "Orbit Copy/" + $0.key, size: $0.value.utf8.count)
        })
        let folder = try await BrowserFolder.copy(selection, in: root, sources: storage) { index in
            Data(entries[index].value.utf8)
        }
        let gravity = try #require(folder.paths.firstIndex(of: FlightRemix.path))
        #expect(await folder.select(gravity))
        #expect(BrowserOrbit.matches(.product("Orbit"), in: folder))
        let stock = try await BrowserOrbit(in: folder, catalog: catalog)
        #expect(stock.fragment.isEmpty)
        try await stock.validate(in: folder)
        let edit = "func gravityV1() -> Float { 4 }\n"
        folder.edit(edit, slot: gravity)
        #expect(await folder.retry())
        let live = try await stock.gravity(in: folder, revision: folder.revision)
        #expect(live == edit)
        let run = try await BrowserOrbit(in: folder, catalog: catalog)
        #expect(FlightRemix.read(run.fragment)?.source == edit)
        #expect(folder.manifest == native)

        for changed in [native + " ", native.replacingOccurrences(of: "0.73.1", with: "0.72.1"),
                        orbitManifest.replacingOccurrences(of: "Examples", with: "Custom")] {
            files["Package.swift"] = changed
            let other = try await BrowserOrbit.copy(files, in: root, sources: storage)
            #expect(await other.select(other.selected))
            #expect(BrowserOrbit.matches(.product("Orbit"), in: other))
            await #expect(throws: BrowserProgram.Issue.self) { try await BrowserOrbit(in: other, catalog: catalog) }
        }
    }
}

@MainActor @Test func browserOrbitLeavesOtherExecutablesAndInvalidLayoutsAlone() async throws {
    try await withFolder { root, storage in
        var files = catalog
        files["Package.swift"] = """
        import PackageDescription
        let package = Package(name: "Orbit", targets: [.executableTarget(name: "Orbit", path: "Orbit")])
        """
        let other = try await BrowserOrbit.copy(files, in: root, sources: storage)
        #expect(await other.select(other.selected))
        #expect(!BrowserOrbit.matches(.product("Orbit"), in: other))
        _ = try await BrowserProgram(.product("Orbit"), in: other)
        files["Package.swift"] = orbitManifest.replacingOccurrences(of: #"path: "Orbit""#, with: #"path: "Other""#)
        let misplaced = try await BrowserOrbit.copy(files, in: root, sources: storage)
        #expect(await misplaced.select(misplaced.selected))
        #expect(!BrowserOrbit.matches(.product("Orbit"), in: misplaced))
        files["Package.swift"] = orbitManifest
        files[solar] = nil
        let incomplete = try await BrowserOrbit.copy(files, in: root, sources: storage)
        #expect(await incomplete.select(incomplete.selected))
        #expect(!BrowserOrbit.matches(.product("Orbit"), in: incomplete))
    }
}

@MainActor @Test func browserOrbitNeverSubstitutesStockForUnsupportedEdits() async throws {
    try await withFolder { root, storage in
        for (path, text) in [("Package.swift", orbitManifest + "\n// Edited"), (solar, "// Other world"),
                             ("Other/Extra.swift", "// Extra source"), (FlightRemix.path, ""),
                             (OrbitOpeningSettings.path, "// Custom settings")] {
            var files = catalog
            files[path] = text
            let folder = try await BrowserOrbit.copy(files, in: root, sources: storage)
            #expect(await folder.select(folder.selected))
            #expect(BrowserOrbit.matches(.product("Orbit"), in: folder))
            do {
                _ = try await BrowserOrbit(in: folder, catalog: catalog)
                Issue.record("Ran Orbit despite changes to \(path)")
            } catch let error as BrowserProgram.Issue {
                #expect(error.description.contains(URL(fileURLWithPath: path).lastPathComponent))
            }
        }
    }
}

@MainActor @Test func browserOrbitChecksAllTabsAndLeavesConflictedDraftsIntact() async throws {
    try await withFolder { root, storage in
        let folder = try await BrowserOrbit.copy(catalog, in: root, sources: storage)
        #expect(await folder.select(folder.selected))
        let run = try await BrowserOrbit(in: folder, catalog: catalog)
        let world = try #require(folder.paths.firstIndex(of: solar))
        let original = try #require(catalog[solar])
        let changed = "// Cafe\u{301}\nstruct SolarSystem {}"
        #expect(try await storage.replace(folder.id, world, original, changed))
        #expect(run.isCurrent(in: folder))
        await #expect(throws: BrowserProgram.Issue.self) { try await run.validate(in: folder) }
        await #expect(throws: BrowserProgram.Issue.self) { try await run.gravity(in: folder, revision: folder.revision) }
        #expect(try await storage.replace(folder.id, world, changed, original))

        let rootSlot = try #require(folder.paths.firstIndex(of: "Package.swift"))
        let manifest = orbitManifest + "\n// Other tab"
        #expect(try await storage.replace(folder.id, rootSlot, orbitManifest, manifest))
        await #expect(throws: BrowserProgram.Issue.self) { try await run.gravity(in: folder, revision: folder.revision) }
        var updated = catalog
        updated["Package.swift"] = manifest
        await #expect(throws: BrowserProgram.Issue.self) { try await BrowserOrbit(in: folder, catalog: updated) }
        // Restore the saved manifest while this tab still sees the peer's version.
        #expect(await folder.select(folder.selected))
        #expect(try await storage.replace(folder.id, rootSlot, manifest, orbitManifest))
        await #expect(throws: BrowserProgram.Issue.self) { try await run.gravity(in: folder, revision: folder.revision) }
        #expect(await folder.select(folder.selected))

        let gravity = try #require(folder.text)
        let peer = gravity.decomposedStringWithCanonicalMapping
        #expect(gravity == peer && !gravity.utf8.elementsEqual(peer.utf8))
        #expect(try await storage.replace(folder.id, folder.selected, gravity, peer))
        await #expect(throws: BrowserProgram.Issue.self) { try await run.gravity(in: folder, revision: folder.revision) }
        await #expect(throws: BrowserProgram.Issue.self) { try await BrowserOrbit(in: folder, catalog: catalog) }
        folder.edit("// My draft", slot: folder.selected)
        #expect(await folder.retry() == false)
        await #expect(throws: BrowserProgram.Issue.self) { try await BrowserOrbit(in: folder, catalog: catalog) }
        #expect(folder.conflict && folder.text == "// My draft")
        #expect(try await storage.read(folder.id, folder.selected).utf8.elementsEqual(peer.utf8))
        // Even matching bytes cannot authorize a draft with a failed save.
        #expect(try await storage.replace(folder.id, folder.selected, peer, "// My draft"))
        await #expect(throws: BrowserProgram.Issue.self) { try await run.gravity(in: folder, revision: folder.revision) }
    }
}

@MainActor @Test func liveGravityAcceptsSuccessiveSavedEditsAndLeavesSyntaxToTheCompiler() async throws {
    try await withFolder { root, storage in
        let source = try #require(catalog[FlightRemix.path])
        let remix = FlightRemix(source: source, tuning: [.init(property: .gravity, value: 4.25, planet: .frost)])
        let files = try OrbitDocument.sources(catalog: catalog, remix: remix)
        let folder = try await BrowserOrbit.copy(files, in: root, sources: storage)
        #expect(await folder.select(folder.selected))
        let run = try await BrowserOrbit(in: folder, catalog: catalog)
        #expect(try await run.gravity(in: folder, revision: folder.revision) == source)
        let limit = String(repeating: "é", count: 4096)
        let escaped = "// " + String(repeating: "\\", count: 6300) + "\n" + source
        for edit in [source.decomposedStringWithCanonicalMapping, "func gravityV1(", limit, escaped] {
            let stale = folder.revision
            folder.edit(edit, slot: folder.selected)
            #expect(await folder.retry())
            await #expect(throws: BrowserProgram.Issue.self) { try await run.gravity(in: folder, revision: stale) }
            let accepted = try await run.gravity(in: folder, revision: folder.revision)
            #expect(accepted.utf8.elementsEqual(edit.utf8))
        }
        let relaunched = try await BrowserOrbit(in: folder, catalog: catalog)
        let restored = try #require(FlightRemix.read(relaunched.fragment))
        #expect(relaunched.fragment.hasPrefix("#orbit2."))
        #expect(restored.source.utf8.elementsEqual(escaped.utf8))
        #expect(restored.tuning == remix.tuning)
        // A valid opening file for a different run is still a companion edit.
        let settings = try #require(folder.paths.firstIndex(of: OrbitOpeningSettings.path))
        let original = try #require(catalog[OrbitOpeningSettings.path])
        #expect(try await storage.replace(folder.id, settings, remix.setup, original))
        await #expect(throws: BrowserProgram.Issue.self) { try await run.gravity(in: folder, revision: folder.revision) }
        #expect(try await storage.replace(folder.id, settings, original, remix.setup))
        for invalid in ["", limit + "a", "bad\0text"] {
            folder.edit(invalid, slot: folder.selected)
            #expect(await folder.retry())
            await #expect(throws: BrowserProgram.Issue.self) { try await run.gravity(in: folder, revision: folder.revision) }
        }
    }
}

@MainActor @Test func liveGravityRequiresTheLaunchedCopySlotsAndSelection() async throws {
    try await withFolder { root, storage in
        let folder = try await BrowserOrbit.copy(catalog, in: root, sources: storage)
        #expect(await folder.select(folder.selected))
        let run = try await BrowserOrbit(in: folder, catalog: catalog)
        let other = try await BrowserOrbit.copy(catalog, in: root, sources: storage)
        #expect(await other.select(other.selected))
        await #expect(throws: BrowserProgram.Issue.self) { try await run.gravity(in: other, revision: other.revision) }

        // Keep the exact same storage and manifest but swap two path labels.
        var paths = folder.paths
        let world = try #require(paths.firstIndex(of: solar))
        let app = try #require(paths.firstIndex(of: "Orbit/OrbitApp.swift"))
        paths.swapAt(world, app)
        try JSONEncoder().encode(paths).write(to: root.appendingPathComponent(folder.id + "/paths.json"))
        let restored = try #require(BrowserFolder.restore(id: folder.id, in: root, sources: storage))
        #expect(await restored.select(restored.selected))
        #expect(restored.path == FlightRemix.path && BrowserOrbit.matches(.product("Orbit"), in: restored))
        await #expect(throws: BrowserProgram.Issue.self) { try await run.gravity(in: restored, revision: restored.revision) }

        #expect(await folder.select(world))
        await #expect(throws: BrowserProgram.Issue.self) { try await run.gravity(in: folder, revision: folder.revision) }
    }
}

@MainActor @Test func liveGravityRechecksRevisionAfterReadingStorage() async throws {
    @MainActor final class Reselect {
        weak var folder: BrowserFolder?
    }
    try await withFolder { root, storage in
        let pending = Reselect()
        let observed = BrowserSources(
            create: storage.create,
            readMany: { id, slots in
                let files = try await storage.readMany(id, slots)
                // Change only the revision between reading and returning the bytes.
                pending.folder?.chooseProduct("Orbit")
                return files
            },
            replace: storage.replace, remove: storage.remove)
        let folder = try await BrowserOrbit.copy(catalog, in: root, sources: observed)
        #expect(await folder.select(folder.selected))
        let run = try await BrowserOrbit(in: folder, catalog: catalog)
        let requested = folder.revision
        pending.folder = folder
        await #expect(throws: BrowserProgram.Issue.self) { try await run.gravity(in: folder, revision: requested) }
        #expect(folder.revision != requested && folder.saved)
    }
}
