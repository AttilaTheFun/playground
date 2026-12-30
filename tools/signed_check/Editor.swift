import Foundation

struct Editor {
    let binary: URL
    let work: URL
    private var home: URL { work.appendingPathComponent("home") }

    private func launch(_ args: [String], input: Data = Data(), hook: [String: String] = [:]) throws -> Child {
        var environment = ProcessInfo.processInfo.environment.filter {
            ["PATH", "TMPDIR", "USER", "LOGNAME", "LANG", "__CF_USER_TEXT_ENCODING", "SECURITYSESSIONID"].contains($0.key)
        }
        environment["HOME"] = home.path
        environment["CFFIXED_USER_HOME"] = home.path
        environment["ISO_SHAKER_RENDERER"] = "component"
        environment.merge(hook) { _, new in new }
        return try Child(binary, args, in: work, environment: environment, input: input)
    }

    private func helper() throws -> Result {
        try launch(["--mcp"], input: StandardIO.handshake).wait(seconds: 15)
    }

    func run(template: String, signed: Bool) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        try StandardIO.disabled(helper())
        try StandardIO.preview(launch(["game-worker"], input: StandardIO.counterInput()).wait(seconds: 30))
        say("Disabled stdio refused requests. Counter ran twice in the same preview worker.")

        let projects = Projects(support: home.appendingPathComponent("Library/Application Support"), signed: signed)
        try projects.seed(template)
        let reports = try exercise(projects)
        if let code = try projects.verify(reports) {
            print("::warning::Signed Keychain write unavailable in juicebox (OSStatus \(code)). Check it on the draft.")
        } else if signed {
            say("Signed guest Keychain values were isolated and retained.")
        }
        say("First → Second → First files and preferences were isolated and retained.")
    }

    private func exercise(_ projects: Projects) throws -> [String] {
        #if os(macOS)
        if Controls.trusted {
            let child = try launch([], hook: ["ISO_SHAKER_OPEN_PROJECT": projects.first.id])
            defer { try? child.stop() }
            let controls = Controls(child.process.processIdentifier)
            var reports: [String] = []
            for (i, project) in projects.route.enumerated() {
                if i > 0 { try controls.select(project.name) }
                try controls.press("run")
                reports.append(try projects.read(project, child: child))
                try controls.press("stop-run")
            }
            say("Ran the three projects in one editor using its sidebar and Run and Stop controls.")
            try controls.press("edit")
            try controls.press("open-mcp-setup")
            try controls.press("mcp-enable")
            do {
                try controls.waitFor("mcp-disable")
                let file = projects.support.appendingPathComponent("shaker/\(projects.first.id)/App.swift")
                try StandardIO.connected(helper(), source: String(contentsOf: file, encoding: .utf8))
            } catch {
                try? controls.press("mcp-disable")
                throw error
            }
            try controls.press("mcp-disable")
            try controls.waitFor("mcp-enable")
            try StandardIO.disabled(helper())
            say("Stdio offered editing only after approval and refused new requests after disconnect.")
            try child.stop()
            return reports
        }
        #endif

        // No permission prompt, injected grant or UI scripting outside the
        // test app. Exercise the real run hook and stored state on relaunch.
        print("::warning::No Accessibility trust in juicebox. Single-window switching and approved stdio still need checking on the draft.")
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
}
