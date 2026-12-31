import Foundation

struct Editor {
    let binary: URL
    let work: URL
    private var home: URL { work.appendingPathComponent("home") }

    private var guestEnvironment: [String: String] {
        var environment = ProcessInfo.processInfo.environment.filter {
            ["PATH", "TMPDIR", "USER", "LOGNAME", "LANG", "__CF_USER_TEXT_ENCODING", "SECURITYSESSIONID"].contains($0.key)
        }
        environment["HOME"] = home.path
        environment["CFFIXED_USER_HOME"] = home.path
        return environment
    }

    private func launch(_ args: [String], input: Data = Data(), hook: [String: String] = [:]) throws -> Child {
        var environment = guestEnvironment
        environment["ISO_SHAKER_RENDERER"] = "component"
        environment.merge(hook) { _, new in new }
        return try Child(binary, args, in: work, environment: environment, input: input)
    }

    private func helper() throws -> Result {
        try launch(["--mcp"], input: StandardIO.handshake).wait(seconds: 15)
    }

    func run(template: String, releaseVersion: String?, trusted: Bool) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        if releaseVersion != nil {
            let login = GuestLogin(home: home) { args in
                try Child(URL(fileURLWithPath: "/usr/bin/security"), args, in: work,
                          environment: guestEnvironment).wait(seconds: 20)
            }
            try login.keepingUserSettings(read: { query in
                try Child(URL(fileURLWithPath: "/usr/bin/security"), query, in: work).wait(seconds: 20)
            }) {
                try check(template: template, releaseVersion: releaseVersion, trusted: trusted)
            }
        } else {
            try check(template: template, releaseVersion: nil, trusted: trusted)
        }
    }

    private func check(template: String, releaseVersion: String?, trusted: Bool) throws {
        let signed = releaseVersion != nil
        try StandardIO.disabled(helper())
        try StandardIO.preview(launch(["game-worker"], input: StandardIO.counterInput()).wait(seconds: 30))
        say("Disabled stdio refused requests. Counter ran twice in the same preview worker.")

        let projects = Projects(support: home.appendingPathComponent("Library/Application Support"), signed: signed)
        try projects.seed(template)
        let reports = try exercise(projects, trusted: trusted)
        try projects.verify(reports)
        if signed { say("Signed guest Keychain values were isolated and retained.") }
        say("First → Second → First files and preferences were isolated and retained.")
        try projects.verifyBundledVersions(releaseVersion)
    }

    private func exercise(_ projects: Projects, trusted: Bool) throws -> [String] {
        #if os(macOS)
        if trusted {
            // Start on the other project's history page. Selecting a saved
            // project in the navigator opens App.swift directly.
            let child = try launch([], hook: ["ISO_SHAKER_OPEN_PROJECT": projects.second.id])
            defer { try? child.stop() }
            let controls = Controls(child.process.processIdentifier)
            var reports: [String] = []
            for project in projects.route {
                let source = try String(contentsOf: projects.source(project), encoding: .utf8)
                try controls.select(project.name, source: source)
                try controls.waitFor("run-product")
                try controls.press("Run", menu: true)
                reports.append(try projects.read(project, child: child))
                try controls.verifyRunWindow(project.name)
                try controls.press("Stop", menu: true)
                try controls.waitFor("run-product")
            }
            say("Ran First → Second → First in separate Run windows from one editor.")
            try controls.press("MCP Setup…", menu: true)
            try permissions(controls, projects: projects)
            try child.stop()
            return reports
        }
        #endif

        // No permission prompt, injected grant or UI scripting outside the
        // test app. Exercise the real run hook and stored state on relaunch.
        print("::warning::Juicebox AXIsProcessTrusted=false. Check one-window switching, both Settings grants, approved stdio edits, run, tap and revocation on the draft.")
        var reports: [String] = []
        for project in projects.route {
            let child = try launch([], hook: ["ISO_SHAKER_RUN_PROJECT": project.id])
            defer { try? child.stop() }
            reports.append(try projects.read(project, child: child))
            try child.stop()
        }
        say("Ran the three projects in separate editor launches.")
        return reports
    }

    #if os(macOS)
    private func permissions(_ controls: Controls, projects: Projects) throws {
        let original = try String(contentsOf: projects.source(projects.first), encoding: .utf8)
        let other = try String(contentsOf: projects.source(projects.second), encoding: .utf8)
        let client = EditorConversation(source: original, send: { input in
            try launch(["--mcp"], input: input).wait(seconds: 30)
        }, saved: { expected in
            try projects.expectSaved(expected, for: projects.first)
            try projects.expectSaved(other, for: projects.second, seconds: 0)
        })
        func grant<T>(_ button: String, check: () throws -> T) throws -> T {
            try controls.press(button)
            let result: T
            do {
                try controls.waitFor("mcp-disable")
                try controls.waitFor("mcp-disconnect")
                let ready = projects.support.appendingPathComponent("ShakerAgent/session.clients")
                for _ in 0..<100 where !FileManager.default.fileExists(atPath: ready.path) { Thread.sleep(forTimeInterval: 0.05) }
                guard FileManager.default.fileExists(atPath: ready.path) else {
                    throw Failure("No local MCP listener in the private editor home")
                }
                result = try check()
            } catch {
                try? controls.press("mcp-disable")
                throw error
            }
            try controls.press("mcp-disable")
            try controls.waitFor("mcp-enable")
            try StandardIO.disabled(helper())
            return result
        }
        try StandardIO.disabled(helper())
        let earlier = try grant("mcp-enable") { try client.editing() }
        say("Editing-only stdio autosaved and restored App.swift, rejected run and a stale edit, then disconnected.")
        try grant("mcp-enable-preview") { try client.preview(refusing: earlier) }
        say("Preview stdio rejected the previous grant and stale tap, ran Counter, kept it after bad Swift and disconnected.")
    }
    #endif
}
