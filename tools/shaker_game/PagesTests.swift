import Foundation
import Testing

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
    let pin = try JSONDecoder().decode([String: String].self,
        from: Data(contentsOf: play.appendingPathComponent("ftls.json")))
    let digest = try #require(pin["reactorSHA256"])
    let url = pages.appendingPathComponent("runtime/ftls/" + digest + "/ftls.wasm")
    let bytes = try Data(contentsOf: url)
    #expect(bytes.starts(with: [0, 97, 115, 109, 1, 0, 0, 0]))
}
