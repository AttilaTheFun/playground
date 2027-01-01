import Foundation

/// A disposable profile for the old build, upgrade, second launch and
/// rollback. Read the preference from its own plist, never UserDefaults.
struct UpgradeProfile {
    let home: URL
    static let old = "BundledProjects/Examples/Sources/Slalom/Course.swift"
    static let game = "BundledOrbit/Orbit/Orbit/Abilities/Gravity.swift"
    static let fresh = "Projects/Examples/Sources/FallingVase/Countertop.swift"
    static let key = "orbit-lost-chord-log-v1"
    static let flight = "2\n1\n0\nMeadow\n" + #"{"controls":[],"orbit":1,"tickRate":120,"ticks":120}"#
    static let preferences = "Library/Preferences/" + ReviewFiles.bundle + ".plist"
    var support: URL { home.appendingPathComponent("Library/Application Support") }
    var root: URL { support.appendingPathComponent("shaker") }
    var backup: URL { support.appendingPathComponent("Shaker Backups/Before 0.75.0") }

    func prepare() throws {
        try ReviewFiles.directory(home)
        try ReviewFiles.directory(home.appendingPathComponent("Library"))
        try ReviewFiles.directory(home.appendingPathComponent("Library/Preferences"))
        let data = try PropertyListSerialization.data(fromPropertyList: [Self.key: Self.flight], format: .binary, options: 0)
        try data.write(to: home.appendingPathComponent(Self.preferences), options: .withoutOverwriting)
    }

    func edit(_ path: String, comment: String) throws -> Data {
        var data = try ReviewFiles.data(root, path)
        guard !data.isEmpty else { throw ReviewFailure("Missing installed source \(path)") }
        data.append(Data("// \(comment)\n".utf8))
        try data.write(to: root.appendingPathComponent(path), options: .atomic)
        return data
    }

    func verify(_ originals: [String: Data], fresh: Data? = nil) throws {
        let bytes = try ReviewFiles.data(home, Self.preferences)
        let prefs = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any]
        guard let value = prefs?[Self.key] as? String, value.utf8.elementsEqual(Self.flight.utf8) else {
            throw ReviewFailure("The old flight was modified")
        }
        for (path, expected) in originals {
            guard try ReviewFiles.data(root, path) == expected else { throw ReviewFailure("Changed original \(path)") }
            guard try ReviewFiles.data(backup, "shaker/" + path) == expected else {
                throw ReviewFailure("Changed backup \(path)")
            }
        }
        guard try ReviewFiles.data(backup, ".complete") == Data("Shaker 0.75\n".utf8) else {
            throw ReviewFailure("Incomplete upgrade backup")
        }
        if let fresh, try ReviewFiles.data(root, Self.fresh) != fresh { throw ReviewFailure("Lost the new edit") }
    }

    static func ready(_ data: Data, previous: Bool) throws -> Bool {
        let report = try JSONDecoder().decode(ProjectStartup.Report.self, from: data)
        guard report.errors.isEmpty else { throw ReviewFailure("Project list reported installation errors") }
        if previous { return report.rows.contains("Examples") && report.rows.contains("Orbit") }
        return report.rows == ["Examples"] && report.opened == ["source"]
    }
}

final class MacUpgrade {
    let tools: ReviewTools
    private var launched = false
    private init(tools: ReviewTools) { self.tools = tools }
    private var base: URL { tools.work }
    private var app: URL { base.appendingPathComponent("Applications/Shaker.app") }
    private var profile: UpgradeProfile { UpgradeProfile(home: base.appendingPathComponent("LibraryRoot")) }
    private let files = ReviewFiles.manager

    static let baseline = "65e51fd26361fac846e401ab2f4ceb0b9f72310a88adc890d1f1e1ba5b3d62c6"

    static func check(before: URL, after: URL) throws {
        guard ReviewFiles.manager.fileExists(atPath: "/Volumes/SystemRoot/proc/self"),
              try ReviewFiles.type(before) == .typeRegular, try ReviewFiles.type(after) == .typeRegular else {
            throw ReviewFailure("Use two trusted Shaker ZIP archives in a disposable macOS guest")
        }
        let work = try ReviewFiles.temporary("upgrade")
        let review = MacUpgrade(tools: ReviewTools(work: work))
        defer {
            // If the app could still be alive, leave its private home intact.
            // The disposable guest will remove it when the job ends.
            if !review.launched { try? ReviewFiles.manager.removeItem(at: work) }
        }
        try review.run(before: before, after: after)
    }

    private func run(before: URL, after: URL) throws {
        let digest = try tools.text("shasum", ["-a", "256", before.path])
        guard digest.split(separator: " ").first.map(String.init) == Self.baseline else {
            throw ReviewFailure("Expected the pinned 0.74.1 archive")
        }
        try profile.prepare()
        let previous = base.appendingPathComponent("Previous.app")
        let next = base.appendingPathComponent("Next/Shaker.app")
        for (archive, bundle) in [(before, app), (after, next)] {
            let directory = bundle.deletingLastPathComponent()
            try ReviewFiles.directory(directory)
            try tools.run("ditto", ["-x", "-k", archive.path, directory.path], seconds: 180)
            try tools.run("codesign", ["--verify", "--strict", "--deep", bundle.path], seconds: 180)
            let info = try ReviewFiles.info(bundle.appendingPathComponent("Contents"))
            guard info["CFBundleExecutable"] as? String == "Shaker",
                  bundle != app || info["CFBundleShortVersionString"] as? String == "0.74.1"
            else { throw ReviewFailure("Unexpected release bundle") }
        }
        try launch(previous: true)
        let originals = [
            UpgradeProfile.old: try profile.edit(UpgradeProfile.old, comment: "Slalom metric changed"),
            UpgradeProfile.game: try profile.edit(UpgradeProfile.game, comment: "Gravity experiments"),
        ]
        try files.moveItem(at: app, to: previous)
        try files.moveItem(at: next, to: app)
        try launch(previous: false)
        try profile.verify(originals)
        let fresh = try profile.edit(UpgradeProfile.fresh, comment: "Countertop material edited")
        try launch(previous: false)
        try profile.verify(originals, fresh: fresh)
        print("PASS upgrade, launch, protected originals, backup and edited Examples")
        try files.moveItem(at: app, to: base.appendingPathComponent("New.app"))
        try files.moveItem(at: previous, to: app)
        try launch(previous: true)
        try profile.verify(originals, fresh: fresh)
        print("PASS rollback without overwriting new or old edits")
    }

    private func launch(previous: Bool) throws {
        let nonce = UUID().uuidString
        let report = profile.root.appendingPathComponent(".startup-\(nonce).json")
        guard !files.fileExists(atPath: report.path) else { throw ReviewFailure("Stale startup report") }
        let binary = app.appendingPathComponent("Contents/MacOS/Shaker").path
        let path = binary.hasPrefix("/private/") ? String(binary.dropFirst(8)) : binary
        let pattern = "^(/private)?" + NSRegularExpression.escapedPattern(for: path) + "([[:space:]]|$)"
        func process() throws -> Int32? {
            try Int32(tools.text("pgrep", ["-n", "-f", pattern], accepting: [0, 1]))
        }
        guard try process() == nil else { throw ReviewFailure("Previous launch still running") }
        launched = true
        try tools.run("open", ["-n", "-a", app.path, "--env", "HOME=" + profile.home.path,
            "--env", "CFFIXED_USER_HOME=" + profile.home.path, "--env", "TZ=UTC",
            "--env", "ISO_SHAKER_PROJECTS_PROBE=" + nonce, "--args", "-ApplePersistenceIgnoreState", "YES"])
        let deadline = ProcessInfo.processInfo.systemUptime + 30
        while ProcessInfo.processInfo.systemUptime < deadline {
            guard let pid = try process(), pid > 1 else { Thread.sleep(forTimeInterval: 0.125); continue }
            let receipt = Result {
                while ProcessInfo.processInfo.systemUptime < deadline {
                    if files.fileExists(atPath: report.path),
                       try UpgradeProfile.ready(ReviewFiles.data(profile.root, report.lastPathComponent), previous: previous) {
                        return
                    }
                    guard kill(pid, 0) == 0 else { throw ReviewFailure("Shaker exited early") }
                    Thread.sleep(forTimeInterval: 0.125)
                }
                throw ReviewFailure("Missing startup receipt")
            }
            // Recheck both the private path and the PID before signaling it.
            guard try process() == pid, kill(pid, SIGTERM) == 0 else {
                throw ReviewFailure("Could not stop the test application safely")
            }
            let until = ProcessInfo.processInfo.systemUptime + 10
            while kill(pid, 0) == 0 {
                guard ProcessInfo.processInfo.systemUptime < until else { throw ReviewFailure("Shaker failed to stop") }
                Thread.sleep(forTimeInterval: 0.125)
            }
            launched = false
            return try receipt.get()
        }
        throw ReviewFailure("Shaker did not start")
    }
}
