import Foundation

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func say(_ message: String) {
    FileHandle.standardOutput.write(Data(("signed-check: " + message + "\n").utf8))
}

enum Juicebox {
    static func accessible(trusted: Bool, required: Bool) throws -> Bool {
        guard trusted || !required else { throw Failure("Juicebox did not grant Accessibility to signed-check (--require-ax)") }
        return trusted
    }

    static func require(macOS: Bool, marker: Bool, environment: [String: String]) throws {
        guard macOS, marker else {
            throw Failure("Only in juicebox. This check starts and stops the editor and writes test projects.")
        }
        for key in ["NIMBUS_GRANT", "NIMBUS_KEYS", "ACTIONS_ID_TOKEN_REQUEST_URL",
                    "ACTIONS_ID_TOKEN_REQUEST_TOKEN", "GH_TOKEN", "GITHUB_TOKEN"] where environment[key] != nil {
            throw Failure("Unset \(key) before starting the check.")
        }
    }
}

/// Exercise the app in the zip using only its own bundled Orbit package.
/// The same linked driver runs in preflight and in the isolated signed boot.
enum EditorChecks {
    enum Mode: String {
        case headless, quit, consent

        var success: String {
            switch self {
            case .headless: "Headless check complete. UI and live editing untested."
            case .quit: "PASS. Autosave, recovery, read-only failure, file switch, Quit and Close."
            case .consent: "PASS. Legacy grant refused, edit-only autosave held until Start Live Preview, Undo and Redo persisted, access revoked."
            }
        }
    }

    static func verify(app: URL, work: URL, trusted: Bool, run: ([String]) throws -> Bool) throws -> [String] {
        let catalog = app.appendingPathComponent("Contents/Resources/OrbitProject.json")
        let modes: [Mode] = trusted ? [.quit, .consent] : [.headless]
        for mode in modes {
            let proof = work.appendingPathComponent(mode.rawValue)
            let flag = "--" + mode.rawValue
            guard !FileManager.default.fileExists(atPath: proof.path),
                  try run(["--app", app.path, "--catalog", catalog.path, "--proof", proof.path, flag]),
                  let log = try? String(contentsOf: proof.appendingPathComponent("steps.log"), encoding: .utf8),
                  let last = log.split(whereSeparator: \.isNewline).last, last == mode.success else {
                throw Failure("Missing complete \(flag) proof from the packaged Shaker app")
            }
        }
        guard !trusted else { return [] }
        return [
            "Juicebox AXIsProcessTrusted=false. Missing --quit coverage for autosave, recovery, read-only Save failure, Cancel, Retry Save, file switch, Close, Quit and relaunch.",
            "Juicebox AXIsProcessTrusted=false. Missing --consent coverage for legacy grant refusal, edit-only autosave, project reopen, Start Live Preview, Undo, Redo and revocation.",
        ]
    }
}

struct Result {
    let status: Int32
    let output: String
    let errors: String

    var diagnostic: String { output + "\n" + errors }

    func requireSuccess(_ operation: String) throws {
        guard status == 0 else { throw Failure("\(operation) exited \(status)") }
    }
}

/// The same invocation for both copies. An unavailable program, signal, timeout
/// or tool error must never pass as a negative assessment.
enum Artifact: String, CaseIterable {
    case app, image

    func assess(original: String, changed: String, run: (String, [String]) throws -> Result) throws {
        guard original != changed else { throw Failure("Expected a separate changed copy") }
        let verify = ["--verify", "--strict"] + (self == .app ? ["--deep"] : [])
        let assess = ["-a", "-vv", "-t"] + (self == .app ? ["exec"] : ["open", "--context", "context:primary-signature"])
        let codesign = "/usr/bin/codesign", spctl = "/usr/sbin/spctl"
        try run(codesign, verify + [original]).requireSuccess("codesign \(rawValue)")
        try run("/usr/bin/xcrun", ["stapler", "validate", original]).requireSuccess("stapler \(rawValue)")
        let decision = try run(spctl, assess + [original])
        try decision.requireSuccess("spctl \(rawValue)")
        guard decision.diagnostic.split(whereSeparator: \.isNewline).contains("source=Notarized Developer ID") else {
            throw Failure("spctl did not report a notarized Developer ID for the \(rawValue)")
        }

        let signature = try run(codesign, verify + [changed])
        let policy = try run(spctl, assess + [changed])
        guard signature.status == 1, Self.rejection(signature.diagnostic) else {
            throw Failure("codesign did not reject the changed \(rawValue) as invalid (exit \(signature.status))")
        }
        guard [1, 3].contains(policy.status), Self.rejection(policy.diagnostic) else {
            throw Failure("spctl did not reject the changed \(rawValue) as invalid (exit \(policy.status))")
        }
    }

    private static func rejection(_ message: String) -> Bool {
        let text = message.lowercased()
        return ["rejected", "invalid signature", "signature invalid", "not signed", "code or signature",
                "sealed resource", "signature has been modified", "info.plist file modified"].contains { text.contains($0) }
    }

    static func changeApp(_ app: URL) throws {
        let info = app.appendingPathComponent("Contents/Info.plist")
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard var values = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: info), options: [], format: &format) as? [String: Any] else {
            throw Failure("Cannot read copied Info.plist")
        }
        values["SignedCheckChange"] = UUID().uuidString
        try PropertyListSerialization.data(fromPropertyList: values, format: format, options: 0)
            .write(to: info, options: .atomic)
    }

    static func changeImage(_ image: URL) throws {
        let file = try FileHandle(forUpdating: image)
        defer { try? file.close() }
        let offset = try file.seekToEnd() / 2
        try file.seek(toOffset: offset)
        guard let byte = try file.read(upToCount: 1)?.first else { throw Failure("Empty disk image") }
        try file.seek(toOffset: offset)
        try file.write(contentsOf: Data([byte ^ 0xff]))
    }

    static func executable(in app: URL, version: String?) throws -> URL {
        let info = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let values = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
              values["CFBundleIdentifier"] as? String == "com.LoganShire.Shaker",
              version == nil || values["CFBundleShortVersionString"] as? String == version,
              let name = values["CFBundleExecutable"] as? String,
              !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
            throw Failure("Unexpected Shaker app identity, version or executable")
        }
        let binary = app.appendingPathComponent("Contents/MacOS").appendingPathComponent(name)
        guard FileManager.default.isExecutableFile(atPath: binary.path),
              binary.resolvingSymlinksInPath() == app.resolvingSymlinksInPath().appendingPathComponent("Contents/MacOS/\(name)") else {
            throw Failure("Missing Shaker executable or unexpected link")
        }
        return binary
    }
}
