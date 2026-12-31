import Foundation

// mac_project_runs.sh links the real build coordinator and Apple run identity.
// Keep the same single program slot as AppleHost. The source identifies the
// installed program, independently of the project requested at launch.
@MainActor enum ShakerHost {
    static var service: RunProbe?
}

@MainActor final class RunProbe {
    private var program = ""
    private let output: URL
    private(set) var builds = 0
    var launches: [(project: String, program: String)] = []

    init(support: URL) {
        output = support.appendingPathComponent("build.wasm")
    }

    func compile(source: String) async throws -> String {
        builds += 1
        await Task.yield()
        program = source
        // Reuse one output path, including on errors, like a compiler
        // whose output file may change before it returns diagnostics.
        try Data(source.utf8).write(to: output, options: .atomic)
        return source == "broken" ? "compile failed" : ""
    }

    func run(project: String) async throws -> String {
        launches.append((project, program))
        return "running"
    }

    func publishWebRun() throws -> URL { throw Failure(message: "Unexpected web run") }
    func webRunSite() -> String { output.deletingLastPathComponent().path }
    func lastBuildPath() -> String { output.path }
}

private struct Failure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

@main enum MacProjectRuns {
    @MainActor static func main() async {
        do { try await check() }
        catch { print("FAIL \(error)"); exit(1) }
    }

    @MainActor private static func check() async throws {
        let support = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let host = RunProbe(support: support)
        ShakerHost.service = host
        let a = UUID().uuidString, b = UUID().uuidString
        let key = UUID().uuidString
        // A single synthetic account, isolated by the namespace supplied to
        // Apple platform services. Never read or write the system keychain.
        var keychain: [String: String] = [:]
        defer {
            for id in [a, b] {
                let domain = "dev.isomer.shaker.run." + id
                UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
            }
        }
        for (index, project) in [a, b, a].enumerated() {
            let app = project == a ? "A" : "B"
            let builds = ProjectBuilds.shared
            _ = try await builds.run(project: project, source: app, current: { true })
            guard host.launches.count == index + 1, let run = host.launches.last,
                  run.project == project, run.program == app else {
                throw Failure(message: "Wrong program or project on launch \(index + 1)")
            }

            let identity = AppleRunIdentity(projectID: run.project, support: support)
            guard identity.home.path == support.appendingPathComponent("runs/" + project).path,
                  identity.bundleIdentifier == "dev.isomer.shaker.run." + project,
                  identity.keychainNamespace == "shaker." + project,
                  let defaults = UserDefaults(suiteName: identity.bundleIdentifier)
            else { throw Failure(message: "Wrong guest identity for \(app)") }

            try FileManager.default.createDirectory(at: identity.home, withIntermediateDirectories: true)
            let file = identity.home.appendingPathComponent("state")
            let expected: String? = index == 2 ? "A" : nil
            guard (try? String(contentsOf: file, encoding: .utf8)) == expected,
                  defaults.string(forKey: key) == expected, keychain[identity.keychainNamespace] == expected
            else { throw Failure(message: "Guest state mixed or lost for \(app)") }
            try Data(run.program.utf8).write(to: file)
            defaults.set(run.program, forKey: key)
            keychain[identity.keychainNamespace] = run.program
            guard try String(contentsOf: file, encoding: .utf8) == app,
                  defaults.string(forKey: key) == app, keychain[identity.keychainNamespace] == app
            else { throw Failure(message: "Could not read back \(app)'s own data") }
            print("PASS \(app) program, home, preferences and keychain namespace")
        }
        // Equal text is insufficient to reuse a different project's module.
        let builds = ProjectBuilds.shared
        let count = host.builds
        _ = try await builds.run(project: b, source: "A", current: { true })
        _ = try await builds.run(project: b, source: "A", current: { true })
        guard host.builds == count + 1, host.launches.last?.project == b else {
            throw Failure(message: "Expected exactly one build for B")
        }
        #if os(macOS)
        let launches = host.launches.count
        let reused = try await builds.webExport(project: b, source: "A")
        guard host.builds == count + 1, reused.wasm == Data("A".utf8),
              reused.runtime.path == support.path else { throw Failure(message: "Wrong cached snapshot") }
        do {
            _ = try await builds.webExport(project: b, source: "broken")
            throw Failure(message: "Exported a failed build")
        } catch where String(describing: error) == "compile failed" {}
        let retry = try await builds.webExport(project: b, source: "A")
        guard host.builds == count + 3, retry.wasm == reused.wasm else {
            throw Failure(message: "Unexpected retry after failed export")
        }
        async let first = builds.webExport(project: a, source: "First edit")
        async let second = builds.webExport(project: b, source: "Second edit")
        let snapshots = try await (first, second)
        guard snapshots.0.wasm == Data("First edit".utf8), snapshots.1.wasm == Data("Second edit".utf8),
              host.launches.count == launches else { throw Failure(message: "Crossed export snapshots or ran the app") }
        print("PASS export reuse, retry and independent simultaneous snapshots without launching")
        #endif
    }
}
