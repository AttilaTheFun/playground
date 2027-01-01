import ArgumentParser
import Foundation
import Testing

private let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
private let empty = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
private let guide = "examples/meridian/index.html"
private let retained = [
    "orbit/index.html": ReleaseInventory.File(size: 3, digest: abc),
    "orbit/assets/OrbitSource.json": ReleaseInventory.File(size: 3, digest: abc),
]

private func pack(_ site: URL, to archive: URL, options: [String] = []) throws {
    let tar = Process()
    tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
    tar.arguments = ["-czf", archive.path, "-C", site.path, "--sort=name"] + options + ["."]
    try tar.run()
    tar.waitUntilExit()
    try #require(tar.terminationStatus == 0)
}

/// Small real archives with the reviewed player paths and known test bytes.
/// Use a separate staging tree so changing it after tar exits is observable.
private func inventory(options: [String] = [], image: ReleaseInventory.File = .init(size: 3, digest: abc),
                       edit: (URL) throws -> Void = { _ in }) throws -> ReleaseInventory {
    let files = FileManager.default
    let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let site = temp.appendingPathComponent("site")
    let archive = temp.appendingPathComponent("shaker-site.tar.gz")
    defer { try? files.removeItem(at: temp) }
    let reviewed = try String(contentsOfFile: "tools/shaker_game/pages.sha256", encoding: .utf8)
    let old = reviewed.split(separator: "\n").map { String($0.dropFirst(66)) }
    let manifest = old.map { "\(abc)  \($0)\n" }.joined()
    let prebuilt = "app/toolchain/667248a92e64ba3a/\(abc).wasm.gz"
    let other = ["assets/docs.json", prebuilt, ".nojekyll", "assets/meridian.webp"]
    for path in ReleaseInventory.required.union(old).union(other).union(retained.keys) {
        let url = site.appendingPathComponent(path)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = path == "app/audio.wasm" ? Data([0, 97, 115, 109, 1, 0, 0, 0, 0, 2, 1, 120])
            : Data((path == guide ? "" : "abc").utf8)
        try data.write(to: url)
    }
    try edit(site)
    try pack(site, to: archive, options: options)
    try Data("later".utf8).write(to: site.appendingPathComponent("app/index.html"))
    return try ReleaseInventory.check(archive: archive, manifest: manifest, examples: Data("abc".utf8),
                                      retained: retained, image: image)
}

@Test func siteComparisonIncludesTheHomepageAndExamples() throws {
    let current = try inventory()
    let rows = current.site.split(separator: "\n").map(String.init)
    #expect(rows.count == 32 && rows == rows.sorted())
    #expect(rows.contains("orbit/index.html\t3\t\(abc)"))
    #expect(rows.contains("play/index.html\t3\t\(abc)"))
    #expect(rows.contains("assets/meridian.webp\t3\t\(abc)"))
    let identical = try current.changes(since: current.site)
    #expect(identical.summary == "32 files (102 bytes) → 32 files (102 bytes). 0 added, 0 removed, 0 changed, 32 unchanged.")
    let header = "Path\tChange\tOld bytes\tOld SHA-256\tNew bytes\tNew SHA-256\n"
    #expect(identical.table == header)

    // Include a same-size replacement and a removed zero-byte file.
    let before = "b5d4045c3f466fa91fe2cc6abe79232a1a57cdf104f7a26e716e0a1e2789df78"
    let baseline = rows.map { row in
        if row.hasPrefix("assets/meridian.webp\t") { return "old.txt\t0\t\(empty)" }
        if row.hasPrefix("index.html\t") { return "index.html\t3\t\(before)" }
        if row.hasPrefix("assets/docs.json\t") { return "assets/docs.json\t0\t\(empty)" }
        return row
    }.sorted().joined(separator: "\n") + "\n"
    let changes = try current.changes(since: baseline)
    #expect(changes.summary == "32 files (96 bytes) → 32 files (102 bytes). 1 added, 1 removed, 2 changed, 29 unchanged.")
    #expect(changes.table == header +
        "assets/docs.json\tchanged\t0\t\(empty)\t3\t\(abc)\n" +
        "assets/meridian.webp\tadded\t-\t-\t3\t\(abc)\n" +
        "index.html\tchanged\t3\t\(before)\t3\t\(abc)\n" +
        "old.txt\tremoved\t0\t\(empty)\t-\t-\n")
}

@Test func siteComparisonRejectsInvalidBaselinesBeforePrintingPaths() throws {
    let current = try inventory()
    let row = "index.html\t3\t\(abc)\n"
    for invalid in [
        "", "\n", String(row.dropLast()), row + "\n", row + row, "Index.html\t3\t\(abc)\n" + row,
        row + "app.js\t3\t\(abc)\n", "../index.html\t3\t\(abc)\n", "```\t3\t\(abc)\n",
        "page\t-1\t\(abc)\n", "page\t03\t\(abc)\n", "page\t3\tbad\n", "page\t3\t\(abc.uppercased())\n",
        row + "page\t\(Int.max)\t\(abc)\n",
    ] {
        #expect(throws: ValidationError.self) { try current.changes(since: invalid) }
    }
}

@Test func audioAnalysisAndPlaybackFilesMustShipWithTheEditor() throws {
    for path in ["app/audio_worker.js", "app/audio.wasm", "app/AuditionEngineWeb.js", "app/AuditionPianoWeb.js"] {
        #expect(throws: ValidationError.self) { try inventory(options: ["--exclude=./" + path]) }
        #expect(throws: ValidationError.self) {
            try inventory { try Data().write(to: $0.appendingPathComponent(path)) }
        }
    }
    #expect(throws: ValidationError.self) {
        try inventory { try Data("<!doctype html>".utf8).write(to: $0.appendingPathComponent("app/audio.wasm")) }
    }
}

@Test func coverImageIsRequiredWithExactSizeAndDigest() throws {
    #expect(ReleaseInventory.approved.size == 363_820)
    #expect(ReleaseInventory.approved.digest == "4ed27cd9677a0f467237b5248bfc3653e58c8a927e466391b9833e2d55ef333e")
    #expect(throws: ValidationError.self) { try inventory(options: ["--exclude=./assets/meridian.webp"]) }
    #expect(throws: ValidationError.self) { try inventory(image: .init(size: 4, digest: abc)) }
    #expect(throws: ValidationError.self) {
        try inventory { try Data("ABC".utf8).write(to: $0.appendingPathComponent("assets/meridian.webp")) }
    }
}

@Test func rejectChangesAndAdditionalFilesAnywhereInTheArchive() throws {
    let pins = try String(contentsOfFile: "tools/shaker_game/pages.sha256", encoding: .utf8)
    let compiler = try #require(pins.split(separator: "\n").last { $0.contains("runtime/ftls/") })
    for path in [
        "app/assets/Examples.zip", "app/assets/other.zip", "play/extra.js", "runtime/ftls/extra.wasm",
        "orbit/index.html", "orbit/assets/OrbitSource.json", "orbit/extra.js",
        "play/index.html", String(compiler.dropFirst(66)),
        "assets/studio.webp", "assets/new.PNG", "app/film.webm", "video.mov", "demo.mov", "replay.json",
    ] {
        #expect(throws: ValidationError.self, "\(path)") {
            try inventory { try Data("xyz".utf8).write(to: $0.appendingPathComponent(path)) }
        }
    }
    for options in [["--exclude=./app/index.html"], ["--exclude=./play/index.html"],
                    ["--exclude=./orbit/index.html"], ["--exclude=./orbit"],
                    ["--transform=s,orbit/assets,orbit/Assets,"], ["./orbit/index.html"],
                    ["--exclude=./examples/meridian/index.html"], ["./index.html"], ["app/index.html"],
                    ["--transform=s,assets/docs.json,../docs.json,"]] {
        #expect(throws: ValidationError.self, "\(options)") { try inventory(options: options) }
    }
}

@Test func rejectRenamedMediaAndSavedProfiles() throws {
    let take = #"{"tickRate":120,"ticks":0,"controls":{}}"#
    for bytes in [
        Data([137, 80, 78, 71, 13, 10, 26, 10]), Data([26, 69, 223, 163]), Data("0000ftypmp42".utf8),
        Data(take.utf8), Data("2\n1\n0\nFrost\n\(take)".utf8), Data("https://example.org/app/#take1.QQ==.10".utf8),
    ] {
        #expect(throws: ValidationError.self) {
            try inventory { try bytes.write(to: $0.appendingPathComponent("assets/docs.json")) }
        }
    }
}

@Test func rejectLinksEvenWhenTheTargetIsInTheArchive() throws {
    let files = FileManager.default
    #expect(throws: ValidationError.self) {
        try inventory { try files.createSymbolicLink(atPath: $0.appendingPathComponent("copy.html").path,
                                                     withDestinationPath: "index.html") }
    }
    #expect(throws: ValidationError.self) {
        try inventory { try files.linkItem(at: $0.appendingPathComponent("index.html"),
                                          to: $0.appendingPathComponent("copy.html")) }
    }
}

@Test func retainedInventoryIsPinnedIndependentlyOfOtherPages() throws {
    let baseline = try String(contentsOfFile: "tools/shaker_game/site-0.76.1.tsv", encoding: .utf8)
    let pins = try PublishedPage.pins(baseline)
    #expect(pins.count == 42)
    #expect(pins["orbit/index.html"]?.size == 2417)
    #expect(pins["examples/orbit/index.html"] == nil)
    let digest = try #require(pins["orbit/index.html"]?.digest)
    let altered = baseline.replacingOccurrences(of: digest, with: abc)
    #expect(throws: ValidationError.self) { try PublishedPage.pins(altered) }

    let files = FileManager.default
    let site = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: site, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: site) }
    let fake = site.appendingPathComponent("fake.tar.gz")
    try Data("test".utf8).write(to: fake)
    #expect(throws: ValidationError.self) { try PublishedPage.stage(in: site, baseline: baseline, local: fake) }
    #expect(try files.contentsOfDirectory(atPath: site.path) == ["fake.tar.gz"])
}

@Test func retainedDirectoryIsCompleteOrAbsent() throws {
    let files = FileManager.default
    let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let published = temp.appendingPathComponent("old")
    let site = temp.appendingPathComponent("new")
    let archive = temp.appendingPathComponent("old.tar.gz")
    defer { try? files.removeItem(at: temp) }
    try files.createDirectory(at: site, withIntermediateDirectories: true)
    try Data("new".utf8).write(to: site.appendingPathComponent("index.html"))
    for path in Array(retained.keys) + ["index.html", "examples/orbit/index.html"] {
        let destination = published.appendingPathComponent(path)
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: destination)
    }
    func stage() throws {
        let work = temp.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: work) }
        try PublishedPage.restore(archive, into: site, work: work, expected: retained)
    }
    try pack(published, to: archive, options: ["--exclude=./orbit/index.html"])
    #expect(throws: ValidationError.self) { try stage() }
    try Data("xyz".utf8).write(to: published.appendingPathComponent("orbit/index.html"))
    try pack(published, to: archive)
    #expect(throws: ValidationError.self) { try stage() }
    #expect(try files.contentsOfDirectory(atPath: site.path) == ["index.html"])

    try Data("abc".utf8).write(to: published.appendingPathComponent("orbit/index.html"))
    try pack(published, to: archive)
    try stage()
    #expect(try files.contentsOfDirectory(atPath: site.path).sorted() == ["index.html", "orbit"])
    #expect(try Data(contentsOf: site.appendingPathComponent("index.html")) == Data("new".utf8))
    for path in retained.keys {
        #expect(try Data(contentsOf: site.appendingPathComponent(path)) == Data("abc".utf8))
    }
    #expect(throws: ValidationError.self) { try stage() }
}

@Test func releasePreservesEveryPublishedPlayerFile() throws {
    let baseline = try String(contentsOfFile: "tools/shaker_game/site-0.76.1.tsv", encoding: .utf8)
    let before = try ReleaseInventory.parse(baseline).mapValues(\.digest)
    var actual = before
    let manifest = try String(contentsOfFile: "tools/shaker_game/pages.sha256", encoding: .utf8)
    for row in manifest.split(separator: "\n") {
        let columns = row.split(separator: " ")
        try #require(columns.count == 2)
        actual[String(columns[1])] = String(columns[0])
    }
    try ReleaseInventory.checkPlayer(actual, since: baseline)
    for path in actual.keys where path.hasPrefix("play/") || path.hasPrefix("runtime/ftls/") {
        var unexpected = actual
        unexpected[path] = actual[path] == before[path] ? abc : before[path]
        #expect(throws: ValidationError.self) {
            try ReleaseInventory.checkPlayer(unexpected, since: baseline)
        }
    }
    var extra = actual
    extra["play/new.js"] = abc
    #expect(throws: ValidationError.self) { try ReleaseInventory.checkPlayer(extra, since: baseline) }
    var missing = actual
    missing["play/Main.swift"] = nil
    #expect(throws: ValidationError.self) { try ReleaseInventory.checkPlayer(missing, since: baseline) }
    let digest = try #require(before["play/runtime.js"])
    let altered = baseline.replacingOccurrences(of: digest, with: abc)
    #expect(throws: ValidationError.self) { try ReleaseInventory.checkPlayer(actual, since: altered) }
}
