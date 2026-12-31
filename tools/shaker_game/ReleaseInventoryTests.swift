import ArgumentParser
import Foundation
import Testing

private let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
private let empty = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
private let guide = "examples/orbit/index.html"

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
    let prebuilt = "app/prebuilt/667248a92e64ba3a/\(abc).wasm.gz"
    let other = ["index.html", "assets/docs.json", prebuilt, ".nojekyll", "assets/orbit.webp"]
    for path in ReleaseInventory.game.union(old).union(other) {
        let url = site.appendingPathComponent(path)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((path == guide ? "" : "abc").utf8).write(to: url)
    }
    try edit(site)
    let tar = Process()
    tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
    tar.arguments = ["-czf", archive.path, "-C", site.path, "--sort=name"] + options + ["."]
    try tar.run()
    tar.waitUntilExit()
    try #require(tar.terminationStatus == 0)
    try Data("later".utf8).write(to: site.appendingPathComponent("orbit/index.html"))
    return try ReleaseInventory.check(archive: archive, manifest: manifest, image: image)
}

@Test func inventoryOnlyContainsTheArchivedGameAndGuide() throws {
    let rows = try inventory().orbit.split(separator: "\n").map(String.init)
    let game = ReleaseInventory.game.subtracting([guide]).sorted()
    #expect(game.count == 42)
    #expect(rows == ["\(guide)\t0\t\(empty)"] + game.map { "\($0)\t3\t\(abc)" })
}

@Test func siteComparisonIncludesTheHomepageAndAllChangesOutsideOrbit() throws {
    let current = try inventory()
    let rows = current.site.split(separator: "\n").map(String.init)
    #expect(rows.count == 64 && rows == rows.sorted())
    #expect(rows.contains("play/index.html\t3\t\(abc)"))
    #expect(rows.contains("assets/orbit.webp\t3\t\(abc)"))
    let identical = try current.changes(since: current.site)
    #expect(identical.summary == "64 files (189 bytes) → 64 files (189 bytes). 0 added, 0 removed, 0 changed, 64 unchanged.")
    let header = "Path\tChange\tOld bytes\tOld SHA-256\tNew bytes\tNew SHA-256\n"
    #expect(identical.table == header)

    // Include a same-size replacement and a removed zero-byte file.
    let before = "b5d4045c3f466fa91fe2cc6abe79232a1a57cdf104f7a26e716e0a1e2789df78"
    let baseline = rows.map { row in
        if row.hasPrefix("assets/orbit.webp\t") { return "old.txt\t0\t\(empty)" }
        if row.hasPrefix("index.html\t") { return "index.html\t3\t\(before)" }
        if row.hasPrefix("assets/docs.json\t") { return "assets/docs.json\t0\t\(empty)" }
        return row
    }.sorted().joined(separator: "\n") + "\n"
    let changes = try current.changes(since: baseline)
    #expect(changes.summary == "64 files (183 bytes) → 64 files (189 bytes). 1 added, 1 removed, 2 changed, 61 unchanged.")
    #expect(changes.table == header +
        "assets/docs.json\tchanged\t0\t\(empty)\t3\t\(abc)\n" +
        "assets/orbit.webp\tadded\t-\t-\t3\t\(abc)\n" +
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

@Test func orbitScreenshotIsRequiredWithExactSizeAndDigest() throws {
    #expect(ReleaseInventory.approved.size == 115_840)
    #expect(ReleaseInventory.approved.digest == "9e5862ad90f7667aaabe262e05d43496540caca6d638ed82678932e4cd3d5cfc")
    #expect(throws: ValidationError.self) { try inventory(options: ["--exclude=./assets/orbit.webp"]) }
    #expect(throws: ValidationError.self) { try inventory(image: .init(size: 4, digest: abc)) }
    #expect(throws: ValidationError.self) {
        try inventory { try Data("ABC".utf8).write(to: $0.appendingPathComponent("assets/orbit.webp")) }
    }
}

@Test func rejectChangesAndAdditionalFilesAnywhereInTheArchive() throws {
    let pins = try String(contentsOfFile: "tools/shaker_game/pages.sha256", encoding: .utf8)
    let compiler = try #require(pins.split(separator: "\n").last { $0.contains("runtime/ftls/") })
    for path in [
        "orbit/extra.js", "examples/orbit/notes.html", "play/extra.js", "runtime/ftls/extra.wasm",
        "play/index.html", String(compiler.dropFirst(66)),
        "assets/studio.webp", "assets/new.PNG", "app/film.webm", "video.mov", "demo.orbit", "replay.json",
    ] {
        #expect(throws: ValidationError.self, "\(path)") {
            try inventory { try Data("xyz".utf8).write(to: $0.appendingPathComponent(path)) }
        }
    }
    for options in [["--exclude=./orbit/index.html"], ["--exclude=./play/index.html"],
                    ["--exclude=./examples/orbit/index.html"], ["./index.html"], ["orbit/index.html"],
                    ["--transform=s,assets/docs.json,../docs.json,"]] {
        #expect(throws: ValidationError.self, "\(options)") { try inventory(options: options) }
    }
}

@Test func rejectRenamedMediaAndSavedProfilesOutsideOrbit() throws {
    let take = #"{"orbit":2,"tickRate":120,"ticks":0,"controls":{}}"#
    for bytes in [
        Data([137, 80, 78, 71, 13, 10, 26, 10]), Data([26, 69, 223, 163]), Data("0000ftypmp42".utf8),
        Data(take.utf8), Data("2\n1\n0\nFrost\n\(take)".utf8), Data("https://example.org/orbit/#take1.QQ==.10".utf8),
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
