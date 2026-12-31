import Foundation
import ShakerWorkspace
import Testing

private func scratch() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    return root
}

@Test func requireJuiceboxWithNoGrant() throws {
    try Juicebox.require(macOS: true, marker: true, environment: [:])
    #expect(throws: Failure.self) { try Juicebox.require(macOS: false, marker: true, environment: [:]) }
    #expect(throws: Failure.self) { try Juicebox.require(macOS: true, marker: false, environment: [:]) }
    for name in ["NIMBUS_GRANT", "NIMBUS_KEYS", "ACTIONS_ID_TOKEN_REQUEST_URL",
                 "ACTIONS_ID_TOKEN_REQUEST_TOKEN", "GH_TOKEN", "GITHUB_TOKEN"] {
        #expect(throws: Failure.self) { try Juicebox.require(macOS: true, marker: true, environment: [name: ""]) }
    }
}

@Test func stoppedMeansEveryThread() throws {
    let proc = try scratch()
    let files = FileManager.default
    defer { try? files.removeItem(at: proc) }
    func verify() throws { try Juicebox.ended(proc: proc.path, patience: 0) }
    #expect(throws: Failure.self) { try verify() }
    try files.createDirectory(at: proc.appendingPathComponent("1"), withIntermediateDirectories: false)
    try files.createSymbolicLink(atPath: proc.path + "/1/exe", withDestinationPath: "/init")
    let task = proc.appendingPathComponent("77/task/78")
    try files.createDirectory(at: task, withIntermediateDirectories: true)
    let exe = task.appendingPathComponent("exe")
    for program in ["/bin/mldr (deleted)", "/usr/local/bin/darlingserver", "/opt/juicebox/gpu"] {
        try files.createSymbolicLink(atPath: exe.path, withDestinationPath: program)
        #expect(throws: Failure.self) { try verify() }
        try files.removeItem(at: exe)
    }
    try verify()
}

@Test(arguments: Artifact.allCases)
func assessBothCopies(_ artifact: Artifact) throws {
    let ok = Result(status: 0, output: "", errors: "")
    let notarized = Result(status: 0, output: "", errors: "accepted\nsource=Notarized Developer ID\n")
    let changed = "/private/tmp/shaker build/changed.\(artifact == .app ? "app" : "dmg")"
    let plist = "invalid Info.plist (plist or signature have been modified)"
    let image = "invalid signature (code or signature have been modified)"
    let line = "\(changed): " + (artifact == .app ? plist : image)
    let arch = "\nIn architecture: arm64"
    let bad = Result(status: 1, output: "", errors: line + (artifact == .app ? arch : "") + "\n")
    let denied = Result(status: 1, output: "", errors: line + "\n")
    let toolError = Result(status: 1, output: "", errors: "service unavailable")
    func assess(_ results: [Result]) throws {
        var calls = 0
        try artifact.assess(original: "fresh", changed: changed) { executable, args in
            let i = calls
            calls += 1
            #expect(executable == ["/usr/bin/codesign", "/usr/bin/xcrun", "/usr/sbin/spctl", "/usr/bin/codesign", "/usr/sbin/spctl"][i])
            #expect(args.last == (i > 2 ? changed : "fresh"))
            if i == 1 { #expect(args == ["stapler", "validate", "fresh"]) }
            else if i == 0 || i == 3 { #expect(args.contains("--deep") == (artifact == .app)) }
            else { #expect(args.contains("context:primary-signature") == (artifact == .image)) }
            return results[i]
        }
        #expect(calls == 5)
    }
    try assess([ok, ok, notarized, bad, denied])
    try assess([ok, ok, notarized, denied, denied])
    let wrongCode = Result(status: 2, output: "", errors: line)
    for invalid in [
        [bad, ok, notarized, bad, denied], [ok, bad, notarized, bad, denied],
        [ok, ok, denied, bad, denied], [ok, ok, ok, bad, denied],
        [ok, ok, notarized, ok, denied], [ok, ok, notarized, bad, notarized],
        [ok, ok, notarized, toolError, denied], [ok, ok, notarized, bad, toolError],
        [ok, ok, notarized, wrongCode, denied], [ok, ok, notarized, bad, wrongCode],
    ] {
        #expect(throws: Failure.self) { try assess(invalid) }
    }
    for diagnostic in [
        "rejected", "invalid", "modified", "\(changed): invalid signature",
        "other.app: \(artifact == .app ? plist : image)",
        "\(changed): \(artifact == .app ? image : plist)",
        "not \(line)", "\(line) (unexpected)", "\(line)\nservice unavailable",
        "helper failed\n\(line)", line + "\nIn architecture: x86_64",
    ] {
        let error = Result(status: 1, output: "", errors: diagnostic)
        #expect(throws: Failure.self) { try assess([ok, ok, notarized, error, denied]) }
        #expect(throws: Failure.self) { try assess([ok, ok, notarized, bad, error]) }
    }
    let extra = Result(status: 1, output: "", errors: line + arch)
    #expect(throws: Failure.self) { try assess([ok, ok, notarized, bad, extra]) }
    if artifact == .image {
        #expect(throws: Failure.self) { try assess([ok, ok, notarized, extra, denied]) }
    }
    do {
        try assess([ok, ok, notarized, bad, toolError])
        Issue.record("spctl tool error accepted")
    } catch let failure as Failure {
        #expect(failure.description.contains("codesign (exit 1, changed."))
        #expect(failure.description.contains("spctl (exit 1, service unavailable)"))
        #expect(!failure.description.contains("/private/tmp"))
    }
}

@Test func changesOnlyCopiesAndChecksIdentity() throws {
    let work = try scratch()
    let files = FileManager.default
    defer { try? files.removeItem(at: work) }
    let app = work.appendingPathComponent("fresh.app")
    let binary = app.appendingPathComponent("Contents/MacOS/shaker")
    try files.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: binary)
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
    let plist = app.appendingPathComponent("Contents/Info.plist")
    let info = ["CFBundleIdentifier": "com.LoganShire.Shaker", "CFBundleShortVersionString": "1", "CFBundleExecutable": "shaker"]
    let bytes = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
    try bytes.write(to: plist)
    #expect(try Artifact.executable(in: app, version: "1") == binary)
    #expect(throws: Failure.self) { try Artifact.executable(in: app, version: "2") }
    let changed = work.appendingPathComponent("changed.app")
    try files.copyItem(at: app, to: changed)
    try Artifact.changeApp(changed)
    #expect(try Data(contentsOf: changed.appendingPathComponent("Contents/Info.plist")) != bytes)
    #expect(try Data(contentsOf: plist) == bytes)
    let image = work.appendingPathComponent("changed.dmg")
    try Data([1, 2, 3]).write(to: image)
    try Artifact.changeImage(image)
    #expect(try Data(contentsOf: image) == Data([1, 253, 3]))
}

@Test func installedReleasePins() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    try Projects(support: root, signed: false).verifyBundledVersions(nil)
    let projects = Projects(support: root, signed: true)
    let version = OrbitExample.shakerVersion
    let remote = "https://github.com/AttilaTheFun/shaker.git"
    let pin = #".package(url: "\#(remote)", exact: "\#(version)")"#
    let paths = ["shaker/BundledOrbit/Orbit", "shaker/BundledProjects/Examples"]
    func install(_ dependencies: String, in path: String) throws {
        let folder = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = """
        // swift-tools-version: 6.2
        import PackageDescription
        let package = Package(name: "Sample", dependencies: [\(dependencies)], targets: [.executableTarget(name: "Sample")])
        """
        try Data(source.utf8).write(to: folder.appendingPathComponent("Package.swift"))
    }
    for path in paths {
        #expect(throws: Failure.self) { try projects.verifyBundledVersions(version) }
        try install(pin, in: path)
    }
    try projects.verifyBundledVersions(version)
    let stale = pin.replacingOccurrences(of: version, with: "0.0.0")
    for path in paths {
        for invalid in [
            stale,
            pin.replacingOccurrences(of: version, with: "0.73.1"),
            #".package(url: "\#(remote)", revision: "\#(OrbitExample.shakerRevision)")"#,
            pin.replacingOccurrences(of: "exact:", with: "from:"),
            pin.replacingOccurrences(of: remote, with: "https://example.org/shaker.git"),
            pin.replacingOccurrences(of: "url:", with: #"name: "Alias", url:"#),
            pin + #", .package(url: "https://example.org/extra.git", exact: "1.0.0")"#,
        ] {
            try install(invalid, in: path)
            #expect(throws: Failure.self) { try projects.verifyBundledVersions(version) }
        }
        try install(pin, in: path)
    }
    // Even matching manifests cannot override the editor's offline version.
    for path in paths { try install(stale, in: path) }
    #expect(throws: Failure.self) { try projects.verifyBundledVersions("0.0.0") }
}

@Test func projectIdentity() throws {
    let work = try scratch()
    defer { try? FileManager.default.removeItem(at: work) }
    let projects = Projects(support: work, signed: true)
    try projects.seed("__PROJECT__ __ACCOUNT__ __SIGNED__")
    #expect(throws: Failure.self) { try projects.seed("overwrite") }
    #expect(projects.report(projects.first) != projects.report(projects.second))
    for p in projects.route {
        let location = work.appendingPathComponent("shaker/\(p.id)/App.swift")
        #expect(try String(contentsOf: location, encoding: .utf8) == "\(p.name) \(projects.account) true")
    }
    let a = "First empty/First empty/First empty/First end"
    let b = "Second empty/Second empty/Second empty/Second end"
    let back = "First First/First First/First First/First end"
    try projects.verify([a, b, back])
    for mix in [
        [a, a, back], [a, b, a], [a, "Second First/First empty/Second empty/Second end", back],
        [a, "Second empty/Second First/First empty/Second end", back],
        [a, "Second empty/Second empty/Second First/First end", back],
        [a, b, "First First/First First/First empty/empty end"],
    ] {
        #expect(throws: Failure.self) { try projects.verify(mix) }
    }
    let denied = ["First empty/First empty/First write:-25308 end", "Second empty/Second empty/Second write:-25308 end",
                  "First First/First First/First empty/empty end"]
    for status in ["-25291", "-25294", "-25308", "-34018"] {
        let unavailable = denied.map { $0.replacingOccurrences(of: "-25308", with: status) }
        #expect(throws: Failure.self) { try projects.verify(unavailable) }
    }
    let unsigned = Projects(support: work, signed: false)
    let off = ["First empty/First empty/First off end", "Second empty/Second empty/Second off end",
               "First First/First First/First off end"]
    try unsigned.verify(off)
    #expect(throws: Failure.self) { try projects.verify(off) }
}

@Test func workerAndStdio() throws {
    let cold = #"{"screen":{"_0":{"state":{"count":0},"compileMS":1}}}"#
    let warm = #"{"screen":{"_0":{"state":{"count":0},"compileMS":0}}}"#
    try StandardIO.preview(Result(status: 0, output: cold + "\n" + warm, errors: ""))
    #expect(throws: Failure.self) { try StandardIO.preview(Result(status: 0, output: cold + "\n" + cold, errors: "")) }
    try StandardIO.disabled(Result(status: 0, output: "", errors: "Open Shaker"))
    #expect(throws: Failure.self) { try StandardIO.disabled(Result(status: 0, output: "{}", errors: "Open Shaker")) }
    let output = #"""
        {"jsonrpc":"2.0","id":1,"result":{"serverInfo":{"name":"shaker"}}}
        {"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"inspect","annotations":{"readOnlyHint":true}},{"name":"replace_source","annotations":{"readOnlyHint":false}}]}}
        {"jsonrpc":"2.0","id":3,"result":{"content":[{"text":"{\"source\":\"guest\"}"}]}}
        """#
    let connected = Result(status: 0, output: output, errors: "")
    try StandardIO.connected(connected, source: "guest")
    #expect(throws: Failure.self) { try StandardIO.connected(connected, source: "other") }
}

@Test func requireAccessibility() throws {
    #expect(try Juicebox.accessible(trusted: true, required: true))
    #expect(try Juicebox.accessible(trusted: true, required: false))
    #expect(try !Juicebox.accessible(trusted: false, required: false))
    #expect(throws: Failure.self) { try Juicebox.accessible(trusted: false, required: true) }
}

@Test(arguments: [true, false]) func packagedDriverUsesOnlyAppResources(trusted: Bool) throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let app = root.appendingPathComponent("zip/Shaker.app")
    let catalog = app.appendingPathComponent("Contents/Resources/OrbitProject.json")
    var modes = [String]()
    let warnings = try EditorChecks.verify(app: app, work: root, trusted: trusted) { args in
        let mode = try #require(EditorChecks.Mode(rawValue: String((args.last ?? "").dropFirst(2))))
        modes.append(mode.rawValue)
        let evidence = root.appendingPathComponent(mode.rawValue)
        #expect(args == ["--app", app.path, "--catalog", catalog.path, "--proof", evidence.path, "--" + mode.rawValue])
        try FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: false)
        try Data((mode.success + "\n").utf8).write(to: evidence.appendingPathComponent("steps.log"))
        return true
    }
    if trusted {
        #expect(modes == ["quit", "consent"])
        #expect(warnings.isEmpty)
    } else {
        #expect(modes == ["headless"])
        #expect(warnings.count == 2)
        #expect(warnings.allSatisfy { $0.contains("AXIsProcessTrusted=false") })
        for phrase in ["--quit", "Close", "Cancel", "Save failure", "recovery", "--consent",
                       "edit-only autosave", "Start Live Preview", "revocation"] {
            #expect(warnings.contains { $0.contains(phrase) })
        }
    }
}

@Test func partialOrStaleMacDriverProofFails() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let app = root.appendingPathComponent("Shaker.app")
    func verify(_ run: ([String]) throws -> Bool) throws {
        _ = try EditorChecks.verify(app: app, work: root, trusted: true, run: run)
    }
    #expect(throws: Failure.self) { try verify { _ in false } }
    #expect(throws: Failure.self) { try verify { _ in true } }
    var attempted = [String]()
    #expect(throws: Failure.self) {
        try verify { args in
            let evidence = URL(fileURLWithPath: args[5])
            try FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: false)
            attempted.append(evidence.lastPathComponent)
            // A successful Quit report cannot stand in for a Consent run.
            try Data(EditorChecks.Mode.quit.success.utf8).write(to: evidence.appendingPathComponent("steps.log"))
            return true
        }
    }
    #expect(attempted == ["quit", "consent"])
    #expect(throws: Failure.self) { try verify { _ in Issue.record("Reused an old proof directory"); return true } }
}

@Test func editorRequiresAutosavedBytesInTheSelectedProject() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let projects = Projects(support: root, signed: false)
    try projects.seed("__PROJECT__")
    try projects.expectSaved("First", for: projects.first, seconds: 0)
    try Data(StandardIO.counter.utf8).write(to: projects.source(projects.first), options: .atomic)
    try projects.expectSaved(StandardIO.counter, for: projects.first, seconds: 0)
    try projects.expectSaved("Second", for: projects.second, seconds: 0)
    #expect(throws: Failure.self) { try projects.expectSaved("First", for: projects.first, seconds: 0) }
    try FileManager.default.removeItem(at: projects.source(projects.first))
    try FileManager.default.createSymbolicLink(at: projects.source(projects.first),
                                              withDestinationURL: projects.source(projects.second))
    #expect(throws: Failure.self) { try projects.expectSaved("Second", for: projects.first, seconds: 0) }
}

@Test func editorGrantAndRefusalChecks() throws {
    typealias Call = StandardIO.Call
    let calls = [Call("run", ["revision": "a"], .unavailable),
                 Call("replace_source", ["revision": "stale", "source": "x"], .rejected)]
    let packets = try StandardIO.input(calls).split(separator: 10).map {
        try #require(JSONSerialization.jsonObject(with: Data($0)) as? StandardIO.Object)
    }
    #expect(packets.compactMap { $0["id"] as? Int } == [1, 2, 3, 4, 5])
    let transcript = #"""
        {"jsonrpc":"2.0","id":1,"result":{"serverInfo":{"name":"shaker"}}}
        {"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"inspect","annotations":{"readOnlyHint":true}},{"name":"replace_source","annotations":{"readOnlyHint":false}}]}}
        {"jsonrpc":"2.0","id":3,"result":{"content":[{"text":"{\"source\":\"guest\",\"revision\":\"a\"}"}]}}
        {"jsonrpc":"2.0","id":4,"error":{"code":-32602,"message":"Unknown tool or invalid arguments"}}
        {"jsonrpc":"2.0","id":5,"result":{"isError":true,"content":[{"text":"The draft changed."}]}}
        """#
    func check(_ body: String, preview: Bool = false) throws {
        try StandardIO.connected(Result(status: 0, output: body, errors: ""), source: "guest",
                                 preview: preview, calls: calls)
    }
    try check(transcript)
    #expect(throws: Failure.self) { try check(transcript, preview: true) }
    for (before, after) in [
        ("-32602", "-32601"), (#""id":4"#, #""id":5"#),
        (#""isError":true"#, #""isError":false"#), (#""readOnlyHint":false"#, #""readOnlyHint":true"#),
        (#"\"source\":"#, #"\"active\":{},\"source\":"#),
    ] {
        #expect(throws: Failure.self) { try check(transcript.replacingOccurrences(of: before, with: after)) }
    }
}

@Test func loginBelongsOnlyToTheDisposableHome() throws {
    enum Trial: CaseIterable { case existing, creation, setup, missing, exercise, cleanup, changed, pass }
    for trial in Trial.allCases {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("Library/Keychains/login.keychain-db").path
        var operations: [String] = []
        let login = GuestLogin(home: root) { args in
            let action = try #require(args.first)
            operations.append(action)
            let failed = Result(status: 1, output: "", errors: "private diagnostic")
            let ok = Result(status: 0, output: "", errors: "")
            if args == ["list-keychains", "-d", "user"] {
                if trial == .existing { return Result(status: 0, output: "another login", errors: "") }
                return ok
            }
            #expect(args.last == path)
            if action == "create-keychain" {
                if trial == .creation { return failed }
                if trial != .missing { try Data().write(to: URL(fileURLWithPath: path)) }
            } else if action == "set-keychain-settings", trial == .setup { return failed }
            else if action == "delete-keychain", trial == .cleanup { return failed }
            return ok
        }

        var queries: [[String]] = []
        do {
            try login.keepingUserSettings(read: { query in
                queries.append(query)
                let changed = trial == .changed && queries.count == 3
                return Result(status: 0, output: changed ? "wrong" : "original", errors: "")
            }) {
                operations.append("exercise")
                if trial == .exercise { throw Failure("app failed") }
            }
            #expect(trial == .pass)
        } catch {
            #expect(trial != .pass)
            #expect(!String(describing: error).contains("private diagnostic"))
        }
        let pair = [["default-keychain", "-d", "user"], ["list-keychains", "-d", "user"]]
        #expect(queries == pair + pair)
        switch trial {
        case .existing: #expect(operations == ["list-keychains"])
        case .creation: #expect(operations == ["list-keychains", "create-keychain"])
        case .setup, .missing, .exercise, .cleanup, .changed, .pass:
            let opened = ["list-keychains", "create-keychain", "default-keychain", "list-keychains", "set-keychain-settings"]
            let body = trial == .setup || trial == .missing ? [] : ["exercise"]
            #expect(operations == opened + body + ["delete-keychain"])
        }
    }
}
