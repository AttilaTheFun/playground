import Foundation

/// The host has one compiled app. Keep the precise owner and source bytes
/// together, even when SwiftUI has retained a page for each project.
@MainActor
final class ProjectBuilds {
    static let shared = ProjectBuilds()

    private var installed: (project: String, source: String, target: Bool)?
    private var inUse = false
    private var waiting = [CheckedContinuation<Void, Never>]()

    private struct Problem: Error, CustomStringConvertible {
        let description: String
    }

    /// Main actor methods can interleave at every await. Hold this slot
    /// through launch so no other build can replace the host's program
    /// between compile and run (or publishing the local web preview).
    private func acquire() async {
        if inUse {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            inUse = true
        }
    }

    private func release() {
        if waiting.isEmpty { inUse = false }
        else { waiting.removeFirst().resume() }
    }

    #if os(WASI)
    /// Open the shipped Orbit viewport under the same ownership rules as a
    /// compiler launch. Only the validated remix goes to the game.
    func runOrbit(in folder: BrowserFolder, session: String = "", current: () -> Bool) async throws -> BrowserOrbit {
        let revision = folder.revision
        let catalog = try await BrowserProjectHost.orbitCatalog()
        try validate { current() && folder.revision == revision }
        let build = try await BrowserOrbit(in: folder, catalog: catalog)
        await acquire()
        defer { release() }
        try validate { current() && build.isCurrent(in: folder) }
        try await build.validate(in: folder)
        try validate { current() && build.isCurrent(in: folder) }
        guard BrowserProjectHost.service?.runOrbit(folder: folder.id, fragment: build.fragment,
                                                   session: session) == true else {
            throw Problem(description: "Orbit couldn’t start. Return to the project and try Run again.")
        }
        return build
    }
    #endif

    func run(project: String, source: String, onWeb: Bool = false, standalone: Bool = false,
             browserTarget: Bool = false,
             beforeLaunch: (() async throws -> Void)? = nil,
             current: () -> Bool) async throws -> URL? {
        try await build(project: project, source: source, for: onWeb ? .preview : .run,
                        standalone: standalone, browserTarget: browserTarget, beforeLaunch: beforeLaunch, current: current).url
    }

    #if os(macOS)
    /// Snapshot this build before another project takes the compiler slot.
    /// Export never runs the app or starts the preview server.
    func webExport(project: String, source: String) async throws -> (runtime: URL, wasm: Data) {
        let result = try await build(project: project, source: source, for: .website, current: { true })
        guard let site = result.url, let bytes = result.wasm else {
            throw Problem(description: "This build has no web preview. Choose a built website folder.")
        }
        return (site, bytes)
    }
    #endif

    private enum Destination {
        case run, preview
        #if os(macOS)
        case website
        #endif
    }

    private func build(project: String, source: String, for destination: Destination,
                       standalone: Bool = false, browserTarget: Bool = false, beforeLaunch: (() async throws -> Void)? = nil,
                       current: () -> Bool) async throws -> (url: URL?, wasm: Data?) {
        await acquire()
        defer { release() }
        guard let host = ShakerHost.service else { throw Problem(description: "No compiler available.") }
        try validate(current)
        if installed?.project != project || installed?.target != browserTarget ||
            installed?.source.utf8.elementsEqual(source.utf8) != true {
            // Some hosts reuse the linker output path, even on failure.
            installed = nil
            #if os(WASI)
            // Only the standalone project view opts into the development
            // server. Imported folders and new callers always compile locally.
            let diagnostics: String
            if browserTarget {
                guard !standalone, project.hasPrefix("folder-"), let service = BrowserProjectHost.service else {
                    throw Problem(description: "The browser target compiler is unavailable.")
                }
                diagnostics = try await service.compileTarget(sources: source)
            } else if standalone, !project.hasPrefix("folder-"), let service = BrowserProjectHost.service {
                diagnostics = try await service.compileStandalone(source: source)
            } else {
                diagnostics = try await host.compile(source: source)
            }
            #else
            let diagnostics = try await host.compile(source: source)
            #endif
            guard diagnostics.isEmpty else { throw Problem(description: diagnostics) }
            installed = (project, source, browserTarget)
            try validate(current)
        }
        switch destination {
        case .run:
            if let beforeLaunch {
                try await beforeLaunch()
                try validate(current)
            }
            _ = try await host.run(project: project)
            #if os(WASI)
            if !current() {
                host.stop()
                throw Problem(description: "The selection or source changed during launch. Run again.")
            }
            #endif
            return (nil, nil)
        case .preview:
            return (try host.publishWebRun(), nil)
        #if os(macOS)
        case .website:
            let site = host.webRunSite(), binary = host.lastBuildPath()
            guard !site.isEmpty, !binary.isEmpty else { return (nil, nil) }
            let bytes = try Data(contentsOf: URL(fileURLWithPath: binary))
            try Task.checkCancellation()
            return (URL(fileURLWithPath: site, isDirectory: true), bytes)
        #endif
        }
    }

    private func validate(_ current: () -> Bool) throws {
        try Task.checkCancellation()
        guard current() else {
            throw Problem(description: "The selection or source changed during the build. Run again.")
        }
    }

    /// The compile-all launch check also replaces the single host program.
    func check(source: String) async throws -> String {
        await acquire()
        defer { release() }
        installed = nil
        return try await ShakerHost.service?.compile(source: source) ?? "no host"
    }
}
