import Foundation
#if os(macOS)
import CoreAudio
#endif

struct CompactReview {
    let tools: ReviewTools
    let fixture: URL

    static func runtime(_ version: String) throws -> [String] {
        if version.isEmpty { return [] }
        let parts = version.components(separatedBy: ".")
        guard parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else {
            throw ReviewFailure("Expected a numeric iOS runtime version")
        }
        return ["com.apple.CoreSimulator.SimRuntime.iOS-" + parts.joined(separator: "-")]
    }

    static func check(summary: Data, build: Data) throws {
        struct Summary: Decodable { let result: String; let passedTests: Int }
        let report = try JSONDecoder().decode(Summary.self, from: summary)
        guard report.result == "Passed", report.passedTests >= 3,
              build.range(of: Data("** TEST SUCCEEDED **".utf8)) != nil else {
            throw ReviewFailure("Xcode did not report all three compact tests as passed")
        }
    }

    /// The parent proof owns this device. Never terminate an application on
    /// a simulator supplied only by name or ID. The parent deletes the device.
    static func borrowed(_ id: String, devices: Data, parent: Int32,
                         terminate: () -> Void, exercise: () throws -> Void) throws {
        guard ProjectStartup.owns(id, devices: devices, parent: parent) else {
            throw ReviewFailure("Expected a booted simulator created by the calling proof process")
        }
        defer { terminate() }
        try exercise()
    }

    func run(_ arguments: [String]) throws {
        let environment = ProcessInfo.processInfo.environment
        if arguments.count == 3, arguments[0] == "--installed" {
            let id = arguments[1]
            guard UUID(uuidString: id) != nil else { throw ReviewFailure("Expected a simulator UUID") }
            let results = URL(fileURLWithPath: arguments[2], isDirectory: true)
            try Self.borrowed(id, devices: tools.run("xcrun", ["simctl", "list", "devices", "-j"]), parent: getppid()) {
                _ = try? tools.run("xcrun", ["simctl", "terminate", id, ReviewFiles.bundle])
            } exercise: {
                try tools.run("xcrun", ["simctl", "get_app_container", id, ReviewFiles.bundle, "app"])
                try ReviewFiles.directory(results)
                try test(id, results: results)
            }
            return
        }
        guard arguments.count == 2, arguments[0] != "--installed" else {
            throw ReviewFailure("Expected compact SIMULATOR.ipa NEW_RESULTS_FOLDER")
        }
        let archive = URL(fileURLWithPath: arguments[0])
        let results = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let device = environment["PROOF_IOS_DEVICE"] ?? "iPhone 17"
        let runtime = try Self.runtime(environment["PROOF_IOS_RUNTIME"] ?? "")
        guard device.hasPrefix("iPhone "), try ReviewFiles.type(archive) == .typeRegular else {
            throw ReviewFailure("Expected an iPhone simulator model and a simulator archive")
        }
        try ReviewFiles.directory(results)
        try tools.run("ditto", ["-x", "-k", archive.path, tools.work.path], seconds: 180)
        let app = tools.work.appendingPathComponent("Payload/Shaker.app")
        _ = try ReviewFiles.info(app)
        let id = try tools.text("xcrun", ["simctl", "create", "shaker-test-\(getpid())", device] + runtime)
        guard UUID(uuidString: id) != nil else { throw ReviewFailure("No simulator created") }
        print("Created \(id)")
        defer {
            _ = try? tools.run("xcrun", ["simctl", "shutdown", id])
            _ = try? tools.run("xcrun", ["simctl", "delete", id])
        }
        try tools.run("xcrun", ["simctl", "boot", id])
        try tools.run("xcrun", ["simctl", "bootstatus", id, "-b"], seconds: 300)
        try tools.run("xcrun", ["simctl", "install", id, app.path], seconds: 180)
        try test(id, results: results)
    }

    /// Decide on the simulator host before launching a player. The iOS
    /// session can report a speaker even if Core Audio has no devices.
    static func sessionOnly(deviceStatus: Int32, bytes: UInt32, outputStatus: Int32, output: UInt32) throws -> Bool {
        guard deviceStatus == 0, outputStatus == 0, bytes.isMultiple(of: 4) else {
            throw ReviewFailure("Could not determine the simulator host's audio devices")
        }
        return bytes == 0 && output == 0
    }

    #if os(macOS)
    private func exerciseAudio(_ id: String, results: URL) throws -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                  mScope: kAudioObjectPropertyScopeGlobal,
                                                  mElement: kAudioObjectPropertyElementMain)
        var output = kAudioObjectUnknown
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let system = AudioObjectID(kAudioObjectSystemObject)
        let status = AudioObjectGetPropertyData(system, &address, 0, nil, &size, &output)
        address.mSelector = kAudioHardwarePropertyDevices
        let deviceStatus = AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size)
        let silent = try Self.sessionOnly(deviceStatus: deviceStatus, bytes: size, outputStatus: status, output: output)
        let mode = silent ? ["--session-only"] : []
        let result = try tools.run("env", ["bash", "tests/ios_ui_probe/audio-session.sh", id] + mode,
                                   seconds: 420, log: results.appendingPathComponent("audio-session.log"))
        print(String(decoding: result, as: UTF8.self))
        return silent
    }
    #endif

    private func test(_ id: String, results: URL) throws {
        var buildSettings = [String]()
        #if os(macOS)
        if try exerciseAudio(id, results: results) {
            print("Core Audio has no devices. Hardware playback is unverified on this host.")
            buildSettings = ["SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) SHAKER_NO_AUDIO_HARDWARE"]
        }
        #endif
        let probe = tools.work.appendingPathComponent("probe")
        try ReviewFiles.directory(probe)
        for part in ["App", "UITests", "Compact.xcodeproj"] {
            try tools.run("ditto", [fixture.appendingPathComponent(part).path, probe.appendingPathComponent(part).path])
        }
        let receipt = tools.work.appendingPathComponent("test.xcresult")
        let log = results.appendingPathComponent("build.log")
        let outcome = Result {
            try tools.run("xcodebuild", ["test", "-project", probe.appendingPathComponent("Compact.xcodeproj").path,
                "-scheme", "CompactUITests", "-destination", "platform=iOS Simulator,id=" + id,
                "-parallel-testing-enabled", "NO", "-derivedDataPath", tools.work.appendingPathComponent("dd").path,
                "-resultBundlePath", receipt.path] + buildSettings, seconds: 1800, log: log)
        }
        if let text = try? String(contentsOf: log, encoding: .utf8) {
            print(text.split(separator: "\n").suffix(40).joined(separator: "\n"))
        }
        // Keep raw attachments and the Xcode summary even for a failed test.
        if ReviewFiles.manager.fileExists(atPath: receipt.path) {
            try tools.run("xcrun", ["xcresulttool", "export", "attachments", "--path", receipt.path,
                                    "--output-path", results.appendingPathComponent("shots").path], seconds: 180)
            let summary = try tools.run("xcrun", ["xcresulttool", "get", "test-results", "summary", "--path", receipt.path])
            try summary.write(to: results.appendingPathComponent("summary.json"), options: .withoutOverwriting)
        }
        let build = try outcome.get()
        try Self.check(summary: ReviewFiles.data(results, "summary.json"), build: build)
    }
}
