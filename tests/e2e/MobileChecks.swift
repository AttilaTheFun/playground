import Foundation

struct MobileChecks {
    static let usage = """
    bazel run //tests/e2e:mobile -- [android] [ios] [--apk APK] [--ipa IPA] [--review DIR] [--commit SHA] [--edit-only]
    Defaults to both platforms. Run from the checkout root.
    Android requires PROOF_ANDROID_SERIAL for a disposable Waydroid or emulator.
    It installs Shaker and clears only Shaker's data there. Use PROOF_ADB to specify adb.
    iOS uses a new iPhone simulator with the supplied simulator IPA or E2E_IOS_IPA.
    Without staged archives the command builds the corresponding optimized targets.
    With android --edit-only, check just 2048 source editing, relaunch and local Run.
    See tests/e2e/Mobile.md for setup and evidence.
    """
    enum Target: String, CaseIterable { case android, ios }
    let targets: [Target]
    let apk, ipa, review: URL?
    let editOnly: Bool
    let commit: String?
    let adb: String
    let serial: String?
    let device: String?

    init(_ arguments: [String], environment: [String: String]) throws {
        var requested = [Target](), options = [String: String]()
        var args = arguments[...]
        while let argument = args.popFirst() {
            if let target = Target(rawValue: argument), !requested.contains(target) {
                requested.append(target)
            } else if argument == "--edit-only", options[argument] == nil {
                options[argument] = "yes"
            } else if ["--apk", "--ipa", "--review", "--commit"].contains(argument),
                      options[argument] == nil, let value = args.popFirst(), !value.isEmpty, !value.hasPrefix("--") {
                options[argument] = value
            } else {
                throw ReviewFailure(Self.usage)
            }
        }
        editOnly = options["--edit-only"] != nil
        targets = requested.isEmpty ? Target.allCases : requested
        guard !editOnly || targets == [.android] else { throw ReviewFailure("Use --edit-only with android") }
        func url(_ text: String?) -> URL? {
            guard let text, !text.isEmpty else { return nil }
            return URL(fileURLWithPath: text)
        }
        review = url(options["--review"])
        commit = options["--commit"]
        apk = url(options["--apk"])
        ipa = url(options["--ipa"] ?? environment["E2E_IOS_IPA"])
        let sdk = environment["ANDROID_HOME"] ?? environment["ANDROID_SDK_ROOT"]
        adb = environment["PROOF_ADB"] ?? sdk.map { $0 + "/platform-tools/adb" } ?? "adb"
        serial = environment["PROOF_ANDROID_SERIAL"]
        device = environment["PROOF_IOS_DEVICE"] ?? environment["E2E_IOS_DEVICE"]

        if targets.contains(.android) {
            guard environment["ANDROID_SERIAL"] == nil,
                  let serial, !serial.isEmpty, !serial.hasPrefix("-"),
                  serial.wholeMatch(of: /[a-zA-Z0-9_.:-]+/) != nil else {
                throw ReviewFailure("Unset ANDROID_SERIAL and set PROOF_ANDROID_SERIAL to a disposable Android instance")
            }
        }
        if targets.contains(.ios), ["E2E_WEBVIEW_BENCH", "E2E_2048_ONLY"].contains(where: { environment[$0] != nil }) {
            throw ReviewFailure("Legacy sidebar probes have retired. See tests/e2e/compact/README.md")
        }
    }

    private func archive(_ provided: URL?, for target: Target, tools: ReviewTools) throws -> URL {
        let result: URL
        if let provided {
            result = provided
        } else {
            let label: String, flags: [String], suffix: String
            switch target {
            case .android:
                label = "//android/shaker_android_application:shaker_android_application_apk"
                flags = ["-c", "opt"]
                suffix = "_apk.apk"
            case .ios:
                guard FileManager.default.fileExists(
                    atPath: "apple/shaker_ios_application/embedded_toolchain/iphonesimulator/lib") else {
                    throw ReviewFailure("Supply a simulator IPA or stage the embedded simulator compiler")
                }
                label = "//apple/shaker_ios_application:shaker_ios_sim_application"
                flags = ["--ios_multi_cpus=sim_arm64", "-c", "opt", "--define=iso_shaker_embedded=1"]
                suffix = ".ipa"
            }
            try tools.run("env", ["bazel", "build", label] + flags, seconds: 3600)
            let files = try tools.text("env", ["bazel", "cquery", "--output=files", label] + flags)
            let matches = files.split(separator: "\n").filter { $0.hasSuffix(suffix) }
            guard matches.count == 1 else { throw ReviewFailure("Expected a single \(suffix) archive") }
            result = URL(fileURLWithPath: String(matches[0]))
        }
        guard try ReviewFiles.type(result) == .typeRegular,
              result.pathExtension == (target == .android ? "apk" : "ipa") else {
            throw ReviewFailure("Expected a regular archive for \(target.rawValue)")
        }
        return result
    }

    func run(tools: ReviewTools) throws {
        if let review {
            try FileManager.default.createDirectory(at: review, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            guard try ReviewFiles.type(review) == .typeDirectory else { throw ReviewFailure("Invalid review directory") }
        }
        var failures = [String]()
        for target in targets {
            do {
                switch target {
                case .android:
                    guard let serial else { throw ReviewFailure("No disposable serial") }
                    let android = AndroidChecks(adb: adb, serial: serial, tools: tools)
                    try android.verifyDevice()
                    let archive = try archive(apk, for: target, tools: tools)
                    let evidence = try review.map {
                        try AndroidEvidence(directory: $0, commit: commit ?? tools.text("env", ["git", "rev-parse", "HEAD"]),
                                            device: android.device, adb: adb, serial: serial, tools: tools)
                    }
                    try android.exercise(archive: archive, review: evidence, editOnly: editOnly)
                case .ios:
                    if let device { setenv("PROOF_IOS_DEVICE", device, 0) }
                    let archive = try archive(ipa, for: target, tools: tools)
                    let root = try review ?? ReviewFiles.temporary("ios-results")
                    let results = root.appendingPathComponent("ios-compact")
                    print("iOS evidence in \(results.path)")
                    let fixture = URL(fileURLWithPath: "tests/e2e/compact", isDirectory: true)
                    try CompactReview(tools: tools, fixture: fixture).run([archive.path, results.path])
                }
            } catch {
                failures.append("\(target.rawValue) failed. \(error)")
            }
        }
        guard failures.isEmpty else { throw ReviewFailure(failures.joined(separator: "\n")) }
    }
}
