import Foundation

/// The host has one compiled app. Keep the precise owner and source bytes
/// together, even when SwiftUI has retained a page for each project.
@MainActor
final class ProjectBuilds {
    static let shared = ProjectBuilds()

    private var installed: (project: String, source: String)?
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

    private func matches(_ project: String, _ source: String) -> Bool {
        installed?.project == project && installed?.source.utf8.elementsEqual(source.utf8) == true
    }

    private func install(_ project: String, _ source: String) async throws {
        guard let host = ShakerHost.service else { throw Problem(description: "No compiler available.") }
        // Some hosts reuse the linker output path, even on failure.
        installed = nil
        let diagnostics = try await host.compile(source: source)
        guard diagnostics.isEmpty else { throw Problem(description: diagnostics) }
        installed = (project, source)
    }

    func run(project: String, source: String, onWeb: Bool = false,
             current: () -> Bool) async throws -> URL? {
        await acquire()
        defer { release() }
        guard let host = ShakerHost.service else { throw Problem(description: "No compiler available.") }
        try validate(current)
        if !matches(project, source) {
            try await install(project, source)
            try validate(current)
        }
        if onWeb { return try host.publishWebRun() }
        _ = try await host.run(project: project)
        return nil
    }

    // The agent has separate build and launch tools. An intervening
    // build from another window or project invalidates its permission.
    func build(project: String, source: String, current: () -> Bool) async throws {
        await acquire()
        defer { release() }
        try validate(current)
        try await install(project, source)
        try validate(current)
    }

    func launch(project: String, source: String, current: () -> Bool) async throws -> String {
        await acquire()
        defer { release() }
        try validate(current)
        guard matches(project, source), let host = ShakerHost.service else {
            throw Problem(description: "No matching build for this project. Call build first.")
        }
        return try await host.run(project: project)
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
