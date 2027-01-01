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

    func run(project: String, source: String, onWeb: Bool = false, standalone: Bool = false,
             browserTarget: Bool = false,
             beforeLaunch: (() async throws -> Void)? = nil,
             current: () -> Bool) async throws -> URL? {
        try await build(project: project, source: source, for: onWeb ? .preview : .run,
                        standalone: standalone, browserTarget: browserTarget, beforeLaunch: beforeLaunch, current: current).url
    }

    #if os(WASI) || os(Android)
    /// Keep command binaries separate from the last SwiftUI reactor.
    func prepareCommand(_ program: BrowserProgram, id: String, in folder: BrowserFolder,
                        current: () -> Bool) async throws {
        await acquire()
        defer { release() }
        try validate(current)
        guard let main = program.commandMain, let service = BrowserProjectHost.service else {
            throw Problem(description: "The browser command compiler is unavailable.")
        }
        do {
            let diagnostics = try await service.compileCommand(id: id, main: main, sources: program.source)
            guard diagnostics.isEmpty else { throw Problem(description: diagnostics) }
            try await program.validate(in: folder)
            try validate(current)
        } catch {
            service.stopCommand(id: id)
            throw error
        }
    }

    /// The frontend emits the module and relocatable Wasm object. Neither
    /// artifact replaces the last runnable program or goes to a guest.
    func library(_ program: BrowserProgram, in folder: BrowserFolder, current: () -> Bool) async throws -> Data {
        struct Dependency: Decodable {
            var name: String
            var object: Data
            var module: Data
        }
        struct Result: Decodable {
            var dependencies: [Dependency]?
            var diagnostics: String?
            var object: Data?
            var module: Data?
        }
        await acquire()
        defer { release() }
        try validate(current)
        guard let name = program.libraryModule, let service = BrowserProjectHost.service else {
            throw Problem(description: "The browser library compiler is unavailable.")
        }
        let json = try await service.compileLibrary(module: name, sources: program.source)
        try validate(current)
        let result = try JSONDecoder().decode(Result.self, from: Data(json.utf8))
        if let diagnostics = result.diagnostics { throw Problem(description: diagnostics) }
        guard let object = result.object, let module = result.module else {
            throw Problem(description: "The Swift compiler did not produce a library.")
        }
        try await program.validate(in: folder)
        try validate(current)
        var files = [name + ".o": object, name + ".swiftmodule": module]
        for dependency in result.dependencies ?? [] {
            files[dependency.name + ".o"] = dependency.object
            files[dependency.name + ".swiftmodule"] = dependency.module
        }
        return try ProjectExport.zip(files)
    }
    #endif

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
            #elseif os(Android)
            let diagnostics: String
            if browserTarget {
                guard project.hasPrefix("folder-"), let service = BrowserProjectHost.service else {
                    throw Problem(description: "The local package compiler is unavailable.")
                }
                diagnostics = try await service.compileTarget(sources: source)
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
        // Recheck every saved file before launching either a guest or a
        // web preview. Publishing a cached build also needs this check.
        if let beforeLaunch {
            try await beforeLaunch()
            try validate(current)
        }
        switch destination {
        case .run:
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
