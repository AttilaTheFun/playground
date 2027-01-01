import Foundation

/// Run only trusted, matching Bazel archives. The host and XCTest bundle,
/// editor profile and any supplied package clone all live in this one run.
struct Trial {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    let root: URL
    let nonce = UUID().uuidString
    var checkout: URL { root.appendingPathComponent("Checkout.shaker", isDirectory: true) }
    var environment: [String: String] {
        ["CFFIXED_USER_HOME": root.path, "HOME": root.path, "TMPDIR": root.path + "/", "ISO_DRIVER": "none"]
    }

    @discardableResult
    func run(_ path: String, _ arguments: [String], log: Bool = false) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        task.currentDirectoryURL = root
        var env = environment
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        env["DEVELOPER_DIR"] = ProcessInfo.processInfo.environment["DEVELOPER_DIR"]
        if path == "/usr/bin/git" {
            env["GIT_CONFIG_NOSYSTEM"] = "1"
            env["GIT_CONFIG_GLOBAL"] = "/dev/null"
            env["GIT_TERMINAL_PROMPT"] = "0"
            env["GIT_ALLOW_PROTOCOL"] = "file"
        }
        task.environment = env
        let output = root.appendingPathComponent(UUID().uuidString)
        try Data().write(to: output, options: .withoutOverwriting)
        let stream = try FileHandle(forWritingTo: output)
        defer { try? stream.close() }
        task.standardOutput = stream
        task.standardError = stream
        try task.run()
        let deadline = Date(timeIntervalSinceNow: log ? 540 : 60)
        while task.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        if task.isRunning {
            task.terminate()
            throw Failure("\(path) timed out")
        }
        let text = String(decoding: try Data(contentsOf: output), as: UTF8.self)
        if log || task.terminationStatus != 0 { print(text, terminator: "") }
        guard task.terminationStatus == 0 else { throw Failure("\(path) exited \(task.terminationStatus)") }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func command(_ arguments: [String]) throws {
        let revision, product, source, anchor: String
        var expected = [String]()
        var releases = [String]()
        if arguments == ["--check-local-command"] {
            revision = "built-in"
            product = "Receipt"
            source = "Sources/Receipt/App.swift"
            anchor = "print(\"Total\""
            expected = ["Total 42"]
            let files = [
                "Package.swift": """
                // swift-tools-version: 6.0
                import PackageDescription
                let package = Package(
                    name: "Basket",
                    products: [.executable(name: "Receipt", targets: ["Receipt"])],
                    targets: [.target(name: "Basket"), .executableTarget(name: "Receipt", dependencies: ["Basket"])]
                )
                """,
                "Sources/Basket/Total.swift": "public func total(_ amounts: [Int]) -> Int { amounts.reduce(0, +) }\n",
                source: """
                import Basket
                @main struct Receipt {
                    static func main() {
                        print("Total", total([13, 11, 18]))
                    }
                }
                """,
            ]
            for (path, text) in files {
                let file = checkout.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: file, options: .withoutOverwriting)
            }
        } else {
            guard arguments.first == "--trust-checkout", arguments.count >= 8 else {
                throw Failure("Pass --check-local-command or --trust-checkout PATH COMMIT PRODUCT SOURCE ANCHOR --expect TEXT [--release URL VERSION]")
            }
            let repo = URL(fileURLWithPath: arguments[1]).standardizedFileURL
            revision = arguments[2]
            product = arguments[3]
            source = arguments[4]
            anchor = arguments[5]
            guard FileManager.default.fileExists(atPath: repo.path),
                  revision.count == 40 && revision.allSatisfy(\.isHexDigit), !product.isEmpty,
                  source.hasSuffix(".swift"), !anchor.isEmpty else {
                throw Failure("Expected a local Git checkout or bundle, full commit, product and Swift entry point")
            }
            var options = arguments.dropFirst(6)
            while let option = options.popFirst() {
                guard let value = options.popFirst(), !value.isEmpty else { throw Failure("Missing value for \(option)") }
                if option == "--expect" { expected.append(value) }
                else if option == "--release", let version = options.popFirst() {
                    releases.append(value + "  " + version)
                } else { throw Failure("Invalid command option \(option)") }
            }
            guard !expected.isEmpty else { throw Failure("Specify at least one expected result") }
            try run("/usr/bin/git", ["clone", "--quiet", "--no-hardlinks", "--no-checkout", "--no-recurse-submodules",
                                     "--", repo.path, checkout.path])
            try run("/usr/bin/git", ["-C", checkout.path, "checkout", "--quiet", "--detach", revision])
            guard try run("/usr/bin/git", ["-C", checkout.path, "rev-parse", "HEAD"]) == revision
            else { throw Failure("Checkout revision mismatch") }
        }
        let request: [String: Any] = [
            "nonce": nonce, "revision": revision, "product": product, "source": source,
            "anchor": anchor, "releases": releases, "expected": expected,
        ]
        try JSONSerialization.data(withJSONObject: request)
            .write(to: root.appendingPathComponent("CommandCheck.json"), options: .withoutOverwriting)
        print("Testing one native run of \(product) at \(revision). Direct releases: \(releases)")
    }

    /// Keep the host's own timing trace and only allowlisted result fields.
    /// A raw result bundle may contain the launch environment or file paths.
    func reportFailure(_ arguments: [String]) {
        guard arguments.count == 2 || arguments.dropFirst(2).elementsEqual(["--check-local-command"]) else { return }
        let steps = (try? String(contentsOf: root.appendingPathComponent("Steps.log"), encoding: .utf8)) ?? ""
        var details = [String: Any]()
        details["steps"] = steps.split(separator: "\n").map(String.init)
        details["completed"] = (try? Data(contentsOf: root.appendingPathComponent("Completed"))) == Data(nonce.utf8)
        let bundle = root.appendingPathComponent("editor.xcresult")
        if FileManager.default.fileExists(atPath: bundle.path),
           let raw = try? run("/usr/bin/xcrun", ["xcresulttool", "get", "test-results", "tests", "--path", bundle.path]),
           let json = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] {
            details["tests"] = Self.testDetails(json)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: details, options: [.prettyPrinted, .sortedKeys])
        else { return }
        print(String(decoding: data, as: UTF8.self))
        guard let directory = ProcessInfo.processInfo.environment["SHAKER_EDITOR_DIAGNOSTICS"] else { return }
        let name = arguments.count == 2 ? "editor-navigation.json" : "editor-command.json"
        let file = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(name)
        do { try data.write(to: file, options: .withoutOverwriting) }
        catch { print("Could not keep the editor diagnostics. See the job log.") }
    }

    static func testDetails(_ json: [String: Any]) -> [[String: Any]] {
        var tests = [[String: Any]]()
        func visit(_ node: [String: Any]) {
            if let name = node["name"] as? String, name.contains("testInstalledPackageNavigation") {
                var test: [String: Any] = ["name": "testInstalledPackageNavigation"]
                if let value = node["result"] as? String, ["Passed", "Failed", "Skipped"].contains(value) {
                    test["result"] = value
                }
                if let duration = node["durationInSeconds"] as? NSNumber { test["durationInSeconds"] = duration }
                if let children = node["children"] as? [[String: Any]] {
                    test["failures"] = children.filter { $0["nodeType"] as? String == "Failure Message" }.count
                }
                tests.append(test)
            }
            for child in node["children"] as? [[String: Any]] ?? [] { visit(child) }
        }
        for node in json["testNodes"] as? [[String: Any]] ?? [] { visit(node) }
        return tests
    }

    func exercise(_ arguments: [String]) throws {
        guard arguments.count >= 2 else {
            throw Failure("usage: swift run_prebuilt.swift EditorControlHost.zip editor_controls.zip [command options]")
        }
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/xcodebuild")
        else { throw Failure("Use a Mac with Xcode and a graphical session") }
        for archive in arguments.prefix(2) {
            try run("/usr/bin/ditto", ["-x", "-k", URL(fileURLWithPath: archive).standardizedFileURL.path, root.path])
        }
        var env = environment
        env["SHAKER_EDITOR_TEST_RUN"] = nonce
        if arguments.count > 2 {
            try command(Array(arguments.dropFirst(2)))
            env["SHAKER_EDITOR_TEST_COMMAND"] = nonce
        } else {
            print("Offline navigation, audio and slide editing. --check-local-command tests a built-in CLI. --trust-checkout explicitly permits building and running a trusted revision and its dependencies.")
        }

        // rules_apple launches the executable directly on macOS 26 and later
        // to preserve the XCTest environment through Launch Services.
        let hosted = ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26
        let host = root.appendingPathComponent("EditorControlHost.app")
        let binary = host.appendingPathComponent("Contents/MacOS/EditorControlHost")
        let developer = "__PLATFORMS__/MacOSX.platform/Developer"
        env["XCInjectBundleInto"] = binary.path
        env["DYLD_INSERT_LIBRARIES"] = developer + "/usr/lib/libXCTestBundleInject.dylib"
        env["DYLD_FALLBACK_LIBRARY_PATH"] = developer + "/usr/lib"
        env["DYLD_FRAMEWORK_PATH"] = developer + "/Library/Frameworks:__SHAREDFRAMEWORKS__"
        env["DYLD_LIBRARY_PATH"] = env["DYLD_FRAMEWORK_PATH"]
        let target: [String: Any] = [
            "IsAppHostedTestBundle": hosted,
            "TestHostPath": (hosted ? host : binary).path,
            "TestBundlePath": root.appendingPathComponent("editor_controls.xctest").path,
            "TestingEnvironmentVariables": env,
        ]
        let plan = root.appendingPathComponent("EditorControls.xctestrun")
        try PropertyListSerialization.data(fromPropertyList: ["EditorControls": target], format: .xml, options: 0)
            .write(to: plan, options: .withoutOverwriting)
        let result = try run("/usr/bin/xcodebuild", [
            "test-without-building", "-xctestrun", plan.path,
            "-destination", "platform=macOS,variant=macos,arch=arm64",
            "-derivedDataPath", root.appendingPathComponent("DerivedData").path,
            "-resultBundlePath", root.appendingPathComponent("editor.xcresult").path,
        ], log: true)
        guard result.split(whereSeparator: \.isNewline).contains(where: {
            $0.contains("testInstalledPackageNavigation") && $0.contains("passed")
        }) else { throw Failure("Xcode did not report the control test as passed") }
        guard let completed = try? Data(contentsOf: root.appendingPathComponent("Completed")),
              completed == Data(nonce.utf8) else { throw Failure("The control test did not finish this run") }
        if arguments.count > 2 {
            let receipt = try Data(contentsOf: root.appendingPathComponent("Result.json"))
            guard String(decoding: receipt, as: UTF8.self).contains(nonce) else { throw Failure("Missing command result") }
            print(String(decoding: receipt, as: UTF8.self))
        }
    }
}

do {
    let root = URL(fileURLWithPath: "/tmp", isDirectory: true).resolvingSymlinksInPath()
        .appendingPathComponent("test_tmp_dir." + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: root) }
    let trial = Trial(root: root)
    let arguments = Array(CommandLine.arguments.dropFirst())
    do { try trial.exercise(arguments) }
    catch {
        trial.reportFailure(arguments)
        throw error
    }
} catch {
    FileHandle.standardError.write(Data("Editor controls failed. \(error)\n".utf8))
    exit(1)
}
