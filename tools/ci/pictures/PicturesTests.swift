import Foundation
import Testing

struct PicturesTests {
    @Test func baseline() throws {
        func release(_ tag: String, _ date: String, draft: Bool = false, preview: Bool = false,
                     proof: Bool = true) -> Coverage.Release {
            .init(tag_name: tag, draft: draft, prerelease: preview, published_at: date,
                  assets: [.init(name: proof ? "proof.zip" : "app.zip")])
        }
        let releases = [
            release("v0.75.1", "2026-12-31"), release("v0.74.1", "2026-12-30"),
            release("v0.76.1", "2027-01-01", proof: false), release("v0.76.2", "2027-01-02", draft: true),
            release("v0.76.3", "2027-01-03", preview: true), release("v0.77.0", "2027-01-04"),
            release("v0.78.1", "2027-01-05"), release("v0.76.9-beta", "2027-01-06"),
        ]
        #expect(try Coverage.previous(releases, below: "0.77.0") == "v0.75.1")
        #expect(try Coverage.previous(releases, below: "0.78.0") == "v0.77.0")
        #expect(throws: Coverage.Failure.base) { try Coverage.previous(releases, below: "0.74.1") }
    }

    @Test func requirePicturesAndComparisons() throws {
        typealias Row = Coverage.Comparison.Item
        let hash = String(repeating: "a", count: 64)
        let ids = Coverage.required.sorted() + ["web/desktop/another"]
        #expect(ids.count == 33)
        for id in ["ios/phone/live-trace", "ios/phone/reconstruction",
                   "web/desktop/live-trace", "web/desktop/reconstruction", "web/desktop/keyboard"] {
            #expect(Coverage.required.contains(id))
        }
        let images = ids.map { Coverage.Document.Item(id: $0, kind: "screen", sha256: hash) }
        let changed = ids.map { Row(id: $0, status: "changed", sha256: hash, note: nil, base: .init(sha256: hash)) }
        func check(_ items: [Coverage.Document.Item], _ rows: [Row], _ note: String? = nil) throws {
            try Coverage.verify(.init(version: "0.77.1", commit: "abc", items: items),
                                .init(note: note, proof: .init(version: "0.77.1", commit: "abc"),
                                      base: .init(tag: "v0.75.1"), items: rows), tag: "v0.75.1")
        }
        try check(images, changed)
        let added = Row(id: ids[0], status: "added", sha256: hash, note: nil, base: nil)
        let remaining = Array(changed.dropFirst())
        try check(images, [added] + remaining)
        #expect(throws: Coverage.Failure.missing(ids[0])) { try check(Array(images.dropFirst()), remaining) }
        #expect(throws: Coverage.Failure.comparison(ids[0])) { try check(images, remaining) }
        #expect(throws: Coverage.Failure.comparison(ids[0])) { try check(images, [added] + changed) }
        #expect(throws: Coverage.Failure.receipts) { try check(images, changed, "No proof found") }
        for bad in [
            Row(id: ids[0], status: "changed", sha256: hash, note: "no pixels", base: .init(sha256: hash)),
            Row(id: ids[0], status: "unchanged", sha256: hash, note: nil, base: nil),
            Row(id: ids[0], status: "removed", sha256: hash, note: nil, base: nil),
            Row(id: ids[0], status: "added", sha256: "other", note: nil, base: nil),
        ] {
            #expect(throws: Coverage.Failure.comparison(ids[0])) { try check(images, [bad] + remaining) }
        }
    }

    @Test func copySimulatorAndMacOnce() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        for (path, text) in [("apple-packages/shaker_macos_application.zip", "Mac"),
                             ("apple-packages/shaker_ios_application.ipa", "Device"),
                             ("simulator/shaker_ios_sim_application.ipa", "Sim")] {
            let file = root.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        try Pictures.stage(in: root)
        #expect(try Data(contentsOf: root.appendingPathComponent("proof-apps/ios/shaker.ipa")) == Data("Sim".utf8))
        #expect(try Data(contentsOf: root.appendingPathComponent("proof-apps/macos/shaker.zip")) == Data("Mac".utf8))
        #expect(throws: Pictures.Failure.self) { try Pictures.stage(in: root) }
    }

    @Test func eachApplePlatformUsesThePackagedAppAndItsOwnProofFolder() throws {
        var jobs = [(String, Process)]()
        try Pictures.shootApple(kind: "full") { step in
            #expect(step.count == 1)
            jobs.append(contentsOf: step)
        }
        #expect(jobs.map(\.0) == ["macos", "ios"])
        for (platform, process) in jobs {
            let args = try #require(process.arguments)
            #expect(Array(args.suffix(11)) == ["tools/ci/proof.sh", "--stage", "shoot",
                                              "--platform", platform, "--kind", "full",
                                              "--apps", ".ci/proof-apps", "--review",
                                              ".ci/proof-parts/proof-part-" + platform])
        }
        #expect(throws: Pictures.Failure.arguments) { try Pictures.applePictures(kind: "other") }
    }

    @Test func reportCacheAndAnonymousMemoryIndividually() {
        let stats = "anon 2097152\nfile 5242880\nkernel 1048576\nshmem 5000\nfile_mapped 54543\nanon xx\n"
        #expect(Pictures.memoryBreakdown(stats) == ["anon=2 MiB", "file=5 MiB", "kernel=1 MiB", "shmem=0 MiB"])
    }

    @Test func skipTheSimulatorIfMacProofFails() {
        var started: [String] = []
        #expect(throws: Pictures.Failure.stopped) {
            try Pictures.shootApple(kind: "full") { step in
                started.append(contentsOf: step.map(\.0))
                throw Pictures.Failure.stopped
            }
        }
        #expect(started == ["macos"])
    }

    @Test func cancellationAfterBothStartedStopsBoth() throws {
        let jobs = [("one", Pictures.child(["sleep", "30"])), ("two", Pictures.child(["sleep", "30"]))]
        let wake = DispatchSemaphore(value: 0)
        #expect(throws: Pictures.Failure.stopped) {
            try Pictures.join(jobs, wake: wake) { wake.signal() }
        }
        #expect(jobs.allSatisfy { !$0.1.isRunning && $0.1.terminationReason == .uncaughtSignal })
    }

    @Test func bothMustFinish() throws {
        let yes = Pictures.child(["true"]), also = Pictures.child(["true"])
        try Pictures.join([("one", yes), ("two", also)], wake: DispatchSemaphore(value: 0))
        #expect(!yes.isRunning && !also.isRunning)
        for index in 0...1 {
            let other = Pictures.child(["sleep", "30"])
            var jobs = [("one", other)]
            jobs.insert(("bad", Pictures.child(["false"])), at: index)
            let order = jobs
            #expect(throws: Pictures.Failure.self) { try Pictures.join(order, wake: DispatchSemaphore(value: 0)) }
            #expect(!other.isRunning && other.terminationReason == .uncaughtSignal)
        }
    }
}
