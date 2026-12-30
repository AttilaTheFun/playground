import Foundation
import Testing

private let retained = "6593467c2f2bd7cdb60643c64027a991a9aa469c153aed1712759ea9dca7bfd5"

@Test func playerUsesTheReviewedRuntime() throws {
    let pages = URL(fileURLWithPath: "tools/shaker_game/pages")
    let play = pages.appendingPathComponent("play")
    let html = try String(contentsOf: play.appendingPathComponent("index.html"), encoding: .utf8)
    #expect(html.contains(#"<html lang="en" data-runtime="pages">"#))
    #expect(html.contains("Content-Security-Policy"))
    let files = FileManager.default
    let entries = try files.contentsOfDirectory(atPath: play.path)
    #expect(entries.count == 13)
    #expect(!entries.contains("ftls.wasm"))
    let runtime = pages.appendingPathComponent("runtime/ftls")
    func digest(_ url: URL) throws -> String {
        let pin = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
        return try #require(pin["reactorSHA256"])
    }
    let active = try digest(play.appendingPathComponent("ftls.json"))
    #expect(try digest(pages.deletingLastPathComponent().appendingPathComponent("ftls-068.json")) == retained)
    let previous = try digest(pages.deletingLastPathComponent().appendingPathComponent("ftls-069.json"))
    #expect(previous == "411de4678acab937e9310973a4e85674cbffb688d0a1f4ddb19d3b736c8c0096")
    #expect(Set([active, retained, previous]).count == 3)
    #expect(try files.contentsOfDirectory(atPath: runtime.path).sorted() == [active, retained, previous].sorted())
    for hash in [active, retained, previous] {
        let bytes = try Data(contentsOf: runtime.appendingPathComponent(hash + "/ftls.wasm"))
        #expect(bytes.starts(with: [0, 97, 115, 109, 1, 0, 0, 0]))
    }
}

@Test func combineProtectsTheExistingSiteAndChecksItsResult() throws {
    let files = FileManager.default
    let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let tools = URL(fileURLWithPath: "tools/shaker_game")
    let player = tools.appendingPathComponent("pages")
    let marker = Data("existing".utf8)
    try files.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: temp) }

    // Exercise the same executable as the Bazel action. A failed invocation
    // must stop the build even when the conflict is an ancestor of a file.
    let inventory = tools.appendingPathComponent("pages.sha256")
    func assemble(_ path: String, overlay: URL, manifest: URL? = nil, succeeds: Bool) throws {
        let folder = temp.appendingPathComponent(UUID().uuidString)
        let site = folder.appendingPathComponent("site")
        let result = folder.appendingPathComponent("result")
        let existing = site.appendingPathComponent(path)
        try files.createDirectory(at: existing.deletingLastPathComponent(), withIntermediateDirectories: true)
        try marker.write(to: existing)
        let process = Process()
        process.executableURL = tools.appendingPathComponent("combine_player")
        process.arguments = ["--site", site.path, "--player", overlay.path, "--output", result.path,
                             "--manifest", (manifest ?? inventory).path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationReason == .exit)
        #expect((process.terminationStatus == 0) == succeeds, "Combining with \(path)")
        #expect(try Data(contentsOf: existing) == marker)
        if succeeds {
            #expect(try Data(contentsOf: result.appendingPathComponent(path)) == marker)
            #expect(try Data(contentsOf: result.appendingPathComponent("play/index.html"))
                    == Data(contentsOf: player.appendingPathComponent("play/index.html")))
        }
    }
    try assemble("runtime/boot.js", overlay: player, succeeds: true)
    for conflict in ["play", "play/index.html", "play/private", "runtime", "runtime/ftls", "runtime/ftls/existing"] {
        try assemble(conflict, overlay: player, succeeds: false)
    }
    // Copy only this one changed file. The remaining runfiles stay read-only.
    let altered = temp.appendingPathComponent("altered")
    try files.createDirectory(at: altered.appendingPathComponent("play"), withIntermediateDirectories: true)
    try files.createSymbolicLink(at: altered.appendingPathComponent("runtime"),
                                 withDestinationURL: player.appendingPathComponent("runtime"))
    for name in try files.contentsOfDirectory(atPath: player.appendingPathComponent("play").path) {
        let url = altered.appendingPathComponent("play/" + name)
        if name == "player.js" {
            try marker.write(to: url)
        } else {
            try files.createSymbolicLink(at: url, withDestinationURL: player.appendingPathComponent("play/" + name))
        }
    }
    try assemble("runtime/boot.js", overlay: altered, succeeds: false)

    // An updated manifest must not allow the retained compiler to move
    // away from the URL recorded in existing exports.
    let moved = temp.appendingPathComponent("moved")
    let wrong = String(repeating: "f", count: 64)
    let runtimes = moved.appendingPathComponent("runtime/ftls")
    try files.createDirectory(at: runtimes, withIntermediateDirectories: true)
    try files.createSymbolicLink(at: moved.appendingPathComponent("play"),
                                 withDestinationURL: player.appendingPathComponent("play"))
    let original = player.appendingPathComponent("runtime/ftls")
    for hash in try files.contentsOfDirectory(atPath: original.path) {
        try files.createSymbolicLink(at: runtimes.appendingPathComponent(hash == retained ? wrong : hash),
                                     withDestinationURL: original.appendingPathComponent(hash))
    }
    let replacement = temp.appendingPathComponent("moved.sha256")
    let changed = try String(contentsOf: inventory, encoding: .utf8)
        .replacingOccurrences(of: "/\(retained)/", with: "/\(wrong)/")
        .split(separator: "\n").sorted { $0.dropFirst(66) < $1.dropFirst(66) }
    try (changed.joined(separator: "\n") + "\n").write(to: replacement, atomically: false, encoding: .utf8)
    try assemble("runtime/boot.js", overlay: moved, manifest: replacement, succeeds: false)
}
