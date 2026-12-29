import Foundation
import ShakerAutomation
import Testing

@Test func exportOnlySelectedSwiftAndPlayer() throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let player = directory.appendingPathComponent("trusted")
    let output = directory.appendingPathComponent("game")
    try files.createDirectory(at: player, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: directory) }
    for asset in GameSite.assets + ["Main.swift", ".env", "private.txt"] {
        let text = asset == "index.html" ? #"<html lang="en" data-runtime="local">"# : "fixture"
        try Data(text.utf8).write(to: player.appendingPathComponent(asset))
    }
    let source = Data("// </script>\nfunc shakerV1() -> Float { 1 }".utf8)
    func export(_ bytes: Data) throws { try GameSite.export(source: bytes, player: player, to: output) }
    #expect(throws: (any Error).self) { try export(Data([255])) }
    #expect(throws: (any Error).self) { try export(Data(repeating: 0, count: 65537)) }
    let sheet = player.appendingPathComponent("player.css")
    try files.removeItem(at: sheet)
    #expect(throws: (any Error).self) { try export(source) }
    try files.createSymbolicLink(at: sheet, withDestinationURL: player.appendingPathComponent("private.txt"))
    #expect(throws: (any Error).self) { try export(source) }
    #expect(try files.contentsOfDirectory(atPath: directory.path) == ["trusted"])
    try files.removeItem(at: sheet)
    try Data("body{}".utf8).write(to: sheet)
    try export(source)
    #expect(throws: (any Error).self) { try export(Data("replace".utf8)) }
    #expect(try Data(contentsOf: output.appendingPathComponent("Main.swift")) == source)
    #expect(try Set(files.contentsOfDirectory(atPath: output.path)) == Set(GameSite.assets + ["Main.swift","project.json"]))
}
