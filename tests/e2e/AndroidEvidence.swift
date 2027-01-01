import Foundation

/// Keep the preflight command's review format separate from CI release proof.
final class AndroidEvidence {
    private struct Item: Encodable {
        let name, status: String
        let capture, video, log: String?
    }
    private struct Manifest: Encodable {
        let schema = 1, app = "Shaker"
        let version, release, commit, kind, target, device, orientation, started: String
        let items: [Item]
    }

    private let directory: URL
    private let version, commit, device: String
    private let tools: ReviewTools
    private let prefix: [String]
    private let started = ISO8601DateFormatter().string(from: Date())
    private var checks = [Item]()
    private var checksFolder: URL { directory.appendingPathComponent("review-android-e2e-portrait") }

    init(directory: URL, commit: String, device: String, adb: String, serial: String, tools: ReviewTools) throws {
        let build = try String(contentsOfFile: "android/shaker_android_application/BUILD.bazel", encoding: .utf8)
        guard let number = build.firstMatch(of: /version_name\s*=\s*"([^"]+)"/)?.1 else {
            throw ReviewFailure("Missing Android version")
        }
        self.version = String(number)
        self.directory = directory
        self.device = device
        self.commit = commit
        self.tools = tools
        self.prefix = [adb, "-s", serial]
        for folder in [checksFolder, snapshots("portrait"), snapshots("landscape")] {
            try ReviewFiles.directory(folder)
        }
    }

    private func snapshots(_ orientation: String) -> URL {
        directory.appendingPathComponent("review-android-" + orientation)
    }

    private func manifest(_ folder: URL, orientation: String, items: [Item], tests: Bool) throws {
        let summary = Manifest(version: version, release: version, commit: commit, kind: tests ? "ui-test" : "snapshots",
                               target: tests ? "android-e2e" : "android", device: device, orientation: orientation,
                               started: started, items: items)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(summary).write(to: folder.appendingPathComponent("manifest.json"), options: .withoutOverwriting)
        print("Saved \(items.count) items to \(folder.path)")
    }

    private func capture(_ file: URL) throws {
        let image = try tools.run("env", prefix + ["exec-out", "screencap", "-p"])
        guard image.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { throw ReviewFailure("Missing Android PNG") }
        try image.write(to: file, options: .withoutOverwriting)
    }

    func editCapture(_ phase: String) throws {
        try capture(checksFolder.appendingPathComponent("editor-\(phase).png"))
    }

    func screens(_ orientation: String, show: ((String) throws -> Void) throws -> Void) throws {
        let folder = snapshots(orientation)
        var items = [Item]()
        try show { name in
            Thread.sleep(forTimeInterval: 0.6)
            let file = name + ".png"
            try capture(folder.appendingPathComponent(file))
            items.append(Item(name: name, status: "new", capture: file, video: nil, log: nil))
        }
        try manifest(folder, orientation: orientation, items: items, tests: false)
    }

    func check(_ name: String, _ action: () throws -> Void) throws {
        let slug = name.lowercased().replacing(" ", with: "-")
        let movie = checksFolder.appendingPathComponent(slug + ".mp4")
        let screenshot = checksFolder.appendingPathComponent(slug + ".png")
        let stop = try? record(movie)
        let result = Result { try action() }
        let video = stop?()
        let captured = Result { try capture(screenshot) }
        let note: String
        switch (result, captured) {
        case (.failure(let error), _), (_, .failure(let error)): note = String(describing: error)
        default: note = ""
        }
        let image = FileManager.default.fileExists(atPath: screenshot.path) ? screenshot.lastPathComponent : nil
        checks.append(Item(name: name, status: note.isEmpty ? "passed" : "failed", capture: image,
                           video: video, log: note.isEmpty ? "Passed \(name)" : note))
        try result.get()
        try captured.get()
    }

    func finish() throws {
        try manifest(checksFolder, orientation: "portrait", items: checks, tests: true)
    }

    /// Video is optional on devices without an encoder. Stop only the
    /// recorder writing this check's unique file, never a different capture.
    private func record(_ destination: URL) throws -> () -> String? {
        let path = "/sdcard/shaker-\(UUID().uuidString).mp4"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        task.arguments = prefix + ["shell", "screenrecord", "--time-limit", "180", path]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        return { [self] in
            defer { _ = try? tools.run("env", prefix + ["shell", "rm", path]) }
            if task.isRunning {
                let list = try? tools.text("env", prefix + ["shell", "ps", "-A", "-o", "PID,ARGS"])
                for line in list?.split(separator: "\n") ?? [] {
                    let fields = line.split(separator: " ")
                    if fields.count == 5, let pid = Int(fields[0]), pid > 1,
                       fields[1].hasSuffix("screenrecord"), fields[4] == path {
                        _ = try? tools.run("env", prefix + ["shell", "kill", "-INT", String(pid)])
                    }
                }
                let deadline = ContinuousClock.now + .seconds(10)
                while task.isRunning && ContinuousClock.now < deadline { Thread.sleep(forTimeInterval: 0.1) }
                if task.isRunning { kill(task.processIdentifier, SIGKILL) }
            }
            task.waitUntilExit()
            do {
                try tools.run("env", prefix + ["pull", path, destination.path])
                try tools.run("env", ["ffprobe", "-v", "error", destination.path], accepting: [0, 127])
                return destination.lastPathComponent
            } catch {
                try? FileManager.default.removeItem(at: destination)
                return nil
            }
        }
    }
}
