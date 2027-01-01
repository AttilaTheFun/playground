import Foundation

/// The launcher supplies only a disposable home and a fresh report ID per launch.
/// Installation, including the upgrade, is the real app's responsibility.
struct ProjectStartup {
    enum Phase: String, CaseIterable { case first, second, upgrade }
    struct Report: Decodable {
        let rows: [String]
        let errors: [String]
        let opened: [String]?
        let document: [String]?
    }
    enum Issue: String, Error {
        case dirty = "Expected a fresh Shaker home"
        case stale = "A report already exists for this launch"
        case timeout = "No project list report. The sidebar may not have appeared or the report write may have failed."
        case install = "The app reported a project list error"
        case examples = "Expected one Examples row"
        case missingSource = "The Mac sidebar never opened the project’s source editor"
        case missingDocument = "Opening the document package never displayed its source"
        case previous = "Unexpected built-in project row"
        case incomplete = "Missing current package sources"
        case modified = "The previous Examples package was changed"
    }

    let home: String
    let phase: Phase
    let stamp: UUID
    let prepare: Bool
    var expectsEditor = false
    var expectsDocument = false

    // here_simulator() creates proof-<its PID>. No personal, pooled or
    // unbooted simulator is a target, even given its exact device ID.
    static func owns(_ udid: String, devices: Data, parent: Int32) -> Bool {
        struct Device: Decodable { let udid, name, state: String }
        struct List: Decodable { let devices: [String: [Device]] }
        guard parent > 1, UUID(uuidString: udid) != nil,
              let list = try? JSONDecoder().decode(List.self, from: devices) else { return false }
        let matches = list.devices.values.joined().filter { $0.udid == udid }
        return matches.count == 1 && matches[0].state == "Booted" && matches[0].name == "proof-\(parent)"
    }

    /// A .ips has a one-line header followed by the incident. Never collect a
    /// report from the Mac app, an earlier launch or another simulator.
    static func matchesIncident(_ data: Data, udid: String, pid: Int32) -> Bool {
        struct Incident: Decodable { let pid: Int32; let procPath: String }
        guard pid > 1, UUID(uuidString: udid) != nil, let line = data.firstIndex(of: 10),
              let crash = try? JSONDecoder().decode(Incident.self, from: data[(line + 1)...])
        else { return false }
        return crash.pid == pid && crash.procPath.contains("/Devices/\(udid)/data/")
            && crash.procPath.hasSuffix("/Shaker.app/Shaker")
    }

    private var root: URL {
        URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Library/Application Support/shaker")
    }

    // The empty marker and nested source layout from 0.72.1, with a user's edit.
    private static let legacy = [
        "BundledProjects/.shaker-examples": "",
        "BundledProjects/Examples/Package.swift": "// My edited manifest\n",
        "BundledProjects/Examples/Slalom/Main.swift": "func gateWidth() -> Float { 116 }\n",
        "BundledProjects/Examples/ReadingRoom/Sources/ReadingRoom/Scene.swift": "// My furniture\n",
    ]

    private func checkFiles() throws {
        let examples = "Projects/Examples/"
        let roots = ["LivingRoom", "PocketWatch", "FallingVase", "Slalom", "Game2048", "Pokedex", "MapExplorer",
                     "HackerNews", "DatePlanner", "LivingTypography", "MemeCreator"]
        let required = ["Package.swift", "Editor.swift", "Sources/Slalom/Course.swift",
                        "Sources/LivingRoom/LivingRoom.swift"] + roots.map { "Sources/" + $0 + "/App.swift" }
        for path in required.map({ examples + $0 }) {
            guard let data = try? Data(contentsOf: root.appendingPathComponent(path)), !data.isEmpty else {
                throw Issue.incomplete
            }
        }
        if phase == .upgrade {
            for (path, text) in Self.legacy {
                guard (try? Data(contentsOf: root.appendingPathComponent(path))) == Data(text.utf8) else {
                    throw Issue.modified
                }
            }
        }
    }

    func run(timeout: TimeInterval = 90) throws {
        let files = FileManager.default
        guard home.hasPrefix("/"), home != "/", files.fileExists(atPath: home) else { throw Issue.dirty }
        let report = root.appendingPathComponent(".startup-\(stamp.uuidString).json")
        if prepare {
            guard !files.fileExists(atPath: report.path) else { throw Issue.stale }
            if phase == .second { return try checkFiles() }
            guard !files.fileExists(atPath: root.path) else { throw Issue.dirty }
            if phase == .upgrade {
                for (path, text) in Self.legacy {
                    let url = root.appendingPathComponent(path)
                    try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data(text.utf8).write(to: url, options: .withoutOverwriting)
                }
            }
            return
        }

        // onAppear may report the list before all its rows. Each update
        // atomically replaces this launch's receipt. An install error is final.
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var missing = Issue.timeout
        while true {
            if files.fileExists(atPath: report.path) {
                let list = try JSONDecoder().decode(Report.self, from: Data(contentsOf: report))
                guard list.errors.isEmpty else { throw Issue.install }
                if list.rows.filter({ $0 == "Examples" }).count != 1 { missing = .examples }
                else if list.rows != ["Examples"] { missing = .previous }
                else if expectsDocument && list.document != ["opened"] { missing = .missingDocument }
                else if expectsEditor && list.opened != ["source"] { missing = .missingSource }
                else {
                    return try checkFiles()
                }
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw missing }
            Thread.sleep(forTimeInterval: 0.2)
        }
    }
}

#if STARTUP_PROOF
// Compile this single file with xcrun swiftc -parse-as-library -D STARTUP_PROOF.
// Run --mac Shaker.app (or its zip), or --ios Shaker.app --udid UUID from
// the proof's own simulator launcher after the normal captures.
@main enum CheckStartup {
    private struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }
    private static let appID = "com.LoganShire.Shaker"
    private static var files: FileManager { .default }
    private static let work = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private static func log(_ message: String) {
        FileHandle.standardOutput.write(Data("[startup] \(message)\n".utf8))
    }

    // Use private files instead of pipes. A subprocess keeping a descriptor
    // open cannot stall a timeout. Only fixed step names go to CI's log.
    @discardableResult
    private static func tool(_ name: String, _ args: [String], _ step: String, seconds: Int = 30,
                             environment: [String: String] = [:]) throws -> String {
        let url = work.appendingPathComponent(UUID().uuidString)
        try Data().write(to: url, options: .withoutOverwriting)
        defer { try? files.removeItem(at: url) }
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/" + name)
        task.arguments = args
        task.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("SIMCTL_CHILD_") }
            .merging(environment) { _, new in new }
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.standardOutput = output
        let deadline = ProcessInfo.processInfo.systemUptime + Double(seconds)
        do { try task.run() } catch { throw Failure("Cannot start \(step)") }
        while task.isRunning {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                kill(task.processIdentifier, SIGKILL)
                throw Failure("Waited \(seconds) s for \(step)")
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        if name == "pgrep", task.terminationStatus == 1 { return "" }
        guard task.terminationStatus == 0 else { throw Failure("Failed during \(step) (exit \(task.terminationStatus))") }
        return try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func check(_ phase: ProjectStartup.Phase, home: String, expectsEditor: Bool = false,
                              document: URL? = nil, opening: Bool = false,
                              launch: (String, URL?) throws -> () throws -> Void) throws {
        let stamp = UUID()
        try ProjectStartup(home: home, phase: phase, stamp: stamp, prepare: true).run()
        let package = document.map { _ in
            URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Launch-\(stamp.uuidString).shaker", isDirectory: true)
        }
        if let package {
            let sources = package.appendingPathComponent("Sources/Messages")
            try files.createDirectory(at: sources, withIntermediateDirectories: true)
            try Data("""
            // swift-tools-version: 6.2
            import PackageDescription
            let package = Package(name: "Letters", products: [
                .executable(name: "Messages", targets: ["Messages"])
            ], targets: [.executableTarget(name: "Messages")])
            """.utf8).write(to: package.appendingPathComponent("Package.swift"))
            try Data(#"print("Letters")"#.utf8).write(to: sources.appendingPathComponent("main.swift"))
        }
        let stop = try launch(stamp.uuidString, opening ? package : nil)
        do {
            if !opening {
                try ProjectStartup(home: home, phase: phase, stamp: stamp, prepare: false, expectsEditor: expectsEditor).run()
            }
            if let app = document, let package {
                if !opening { try tool("open", ["-a", app.path, package.path], "opening a document with Shaker running") }
                try ProjectStartup(home: home, phase: phase, stamp: stamp, prepare: false, expectsDocument: true).run()
                log("PASS macOS document package on " + (opening ? "cold launch" : "warm launch"))
            }
        } catch {
            try? stop()
            throw error
        }
        try stop()
        let rows = phase == .upgrade ? "Examples and intact user edits" : "Examples"
        log("PASS \(phase.rawValue) start — \(rows)")
    }

    private static func executable(in folder: URL) throws -> String {
        struct Info: Decodable { let CFBundleIdentifier, CFBundleExecutable: String }
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("Info.plist")),
              let info = try? PropertyListDecoder().decode(Info.self, from: data),
              info.CFBundleIdentifier == appID, !info.CFBundleExecutable.isEmpty,
              !info.CFBundleExecutable.hasPrefix("."), !info.CFBundleExecutable.contains("/")
        else { throw Failure("Expected the Shaker.app bundle") }
        return info.CFBundleExecutable
    }

    private static func mac(_ input: URL) throws {
        // Always start a private copy. Match only that copy when ending it.
        guard ["app", "zip"].contains(input.pathExtension) else { throw Failure("Expected the Mac Shaker.app or zip") }
        let app = work.appendingPathComponent("Shaker.app")
        let unpack = input.pathExtension == "zip" ? ["-x", "-k", input.path, work.path] : [input.path, app.path]
        try tool("ditto", unpack, "staging the Mac app", seconds: 120)
        let contents = app.appendingPathComponent("Contents")
        let path = try contents.appendingPathComponent("MacOS").appendingPathComponent(executable(in: contents)).path
        let suffix = path.hasPrefix("/private/") ? String(path.dropFirst(8)) : path
        let pattern = "^(/private)?" + NSRegularExpression.escapedPattern(for: suffix) + "([[:space:]]|$)"
        func processID() throws -> Int32? {
            try Int32(tool("pgrep", ["-n", "-f", pattern], "finding the Mac process", seconds: 5))
        }
        for (number, phase) in (ProjectStartup.Phase.allCases + [.first]).enumerated() {
            let cold = number == ProjectStartup.Phase.allCases.count
            log("Checking macOS \(phase.rawValue) start")
            let home = work.appendingPathComponent(cold ? "document" : phase == .upgrade ? "previous" : "fresh")
            if phase != .second { try files.createDirectory(at: home, withIntermediateDirectories: false) }
            try check(phase, home: home.path, expectsEditor: true,
                      document: cold || phase == .upgrade ? app : nil, opening: cold) { stamp, package in
                var options = ["-n", "-a", app.path]
                if let package { options.append(package.path) }
                try tool("open", options + ["--env", "CFFIXED_USER_HOME=" + home.path,
                                  "--env", "HOME=" + home.path, "--env", "TZ=UTC",
                                  "--env", "ISO_SHAKER_PROJECTS_PROBE=" + stamp,
                                  "--args", "-ApplePersistenceIgnoreState", "YES"], "opening Shaker")
                let deadline = ProcessInfo.processInfo.systemUptime + 30
                while ProcessInfo.processInfo.systemUptime < deadline {
                    if let pid = try processID(), pid > 1 {
                        return {
                            guard try processID() == pid else { throw Failure("Shaker exited before its check ended") }
                            kill(pid, SIGTERM)
                            let until = ProcessInfo.processInfo.systemUptime + 10
                            while kill(pid, 0) == 0 {
                                guard ProcessInfo.processInfo.systemUptime < until else {
                                    if try processID() == pid { kill(pid, SIGKILL) }
                                    throw Failure("Waited 10 s for the Mac app to stop")
                                }
                                Thread.sleep(forTimeInterval: 0.1)
                            }
                        }
                    }
                    Thread.sleep(forTimeInterval: 0.2)
                }
                throw Failure("Waited 30 s for the Mac app to start")
            }
        }
    }

    private static func ios(_ app: URL, udid: String) throws {
        guard app.pathExtension == "app" else { throw Failure("Expected the simulator Shaker.app") }
        _ = try executable(in: app)
        for phase in ProjectStartup.Phase.allCases {
            log("Checking iOS \(phase.rawValue) start")
            if phase != .second {
                let devices = try tool("xcrun", ["simctl", "list", "devices", "-j"], "checking simulator ownership")
                guard ProjectStartup.owns(udid, devices: Data(devices.utf8), parent: getppid()) else {
                    throw Failure("Expected this proof process's disposable booted simulator")
                }
                try tool("xcrun", ["simctl", "uninstall", udid, appID], "resetting the proof app")
                try tool("xcrun", ["simctl", "install", udid, app.path], "installing the proof app", seconds: 120)
            }
            let home = try tool("xcrun", ["simctl", "get_app_container", udid, appID, "data"], "locating the data container")
            try check(phase, home: home) { stamp, _ in
                log("Waiting up to 300 s for simctl to launch Shaker")
                try tool("xcrun", ["simctl", "launch", udid, appID], "simctl to launch Shaker in the iPhone simulator",
                         seconds: 300, environment: ["SIMCTL_CHILD_ISO_SHAKER_PROJECTS_PROBE": stamp, "SIMCTL_CHILD_TZ": "UTC"])
                return {
                    try tool("xcrun", ["simctl", "terminate", udid, appID], "simctl to stop Shaker", seconds: 15)
                }
            }
        }
    }

    // On failure only. Run before the next launch, while this simulator
    // still exists. Keep evidence outside the release's pictures.
    private static func diagnose(_ folder: URL, udid: String, pid: Int32, since: Date) throws {
        let list = try tool("xcrun", ["simctl", "list", "devices", "-j"], "checking simulator ownership")
        guard pid > 1, ProjectStartup.owns(udid, devices: Data(list.utf8), parent: getppid()) else {
            throw Failure("Expected this proof's simulator and app process")
        }
        let reports = files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let entries = try? files.contentsOfDirectory(at: reports, includingPropertiesForKeys: nil)
        for url in entries ?? [] where url.lastPathComponent.hasPrefix("Shaker-") && url.pathExtension == "ips" {
            guard let info = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey,
                                                                 .isSymbolicLinkKey, .fileSizeKey]),
                  info.isRegularFile == true, info.isSymbolicLink == false,
                  let date = info.contentModificationDate, date >= since,
                  let size = info.fileSize, size < 16 * 1024 * 1024,
                  let data = try? Data(contentsOf: url),
                  ProjectStartup.matchesIncident(data, udid: udid, pid: pid) else { continue }
            try data.write(to: folder.appendingPathComponent("Shaker.ips"))
            break
        }
        let output = try tool("xcrun", ["simctl", "spawn", udid, "log", "show", "--style", "compact",
                                        "--last", "3m", "--info", "--predicate", "process == \"Shaker\" AND processID == \(pid)"],
                              "reading the simulator app log")
        try Data(output.utf8.suffix(2 * 1024 * 1024)).write(to: folder.appendingPathComponent("Shaker.log"))
    }

    static func main() {
        do {
            try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: work) }
            let args = CommandLine.arguments
            if args.count == 3, args[1] == "--mac" {
                try mac(URL(fileURLWithPath: args[2]))
            } else if args.count == 5, args[1] == "--ios", args[3] == "--udid" {
                try ios(URL(fileURLWithPath: args[2]), udid: args[4])
            } else if args.count == 6, args[1] == "--diagnose", let pid = Int32(args[4]), let since = Double(args[5]) {
                try diagnose(URL(fileURLWithPath: args[2]), udid: args[3], pid: pid, since: Date(timeIntervalSince1970: since))
            } else {
                throw Failure("Use --mac <app or zip> or --ios <simulator app> --udid <proof device>")
            }
        } catch {
            log("FAILED " + ((error as? Failure)?.message ?? (error as? ProjectStartup.Issue)?.rawValue
                ?? "Unable to prepare the fixture or read the project list"))
            exit(1)
        }
    }
}
#endif
