import Foundation
import Testing

@Test func servesOnlyTheSiteTreeIncludingVersionedAssets() throws {
    let files = FileManager.default
    let scratch = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: scratch) }
    let root = scratch.appendingPathComponent("site")
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("Home".utf8).write(to: root.appendingPathComponent("index.html"))
    let app = root.appendingPathComponent("app")
    try files.createDirectory(at: app, withIntermediateDirectories: false)
    try Data("Editor".utf8).write(to: app.appendingPathComponent("index.html"))
    try Data([0, 97, 115, 109]).write(to: root.appendingPathComponent("app.wasm"))
    let unrelated = scratch.appendingPathComponent("out.txt")
    try Data("Other".utf8).write(to: unrelated)
    try files.createSymbolicLink(at: root.appendingPathComponent("other"), withDestinationURL: unrelated)
    let site = Site(root: root)
    let combined = Site(root: root, mount: .combined)
    #expect(try combined.asset(Site.home).data == Data("Home".utf8))
    #expect(try combined.asset(Site.address + "?renderer=react").data == Data("Editor".utf8))
    #expect(throws: (any Error).self) { try combined.asset("https://shaker.test.invalid/app/") }
    #expect(throws: (any Error).self) { try combined.asset(Site.home + "other") }
    #expect(try site.asset(Site.address).data == Data("Home".utf8))
    #expect(try site.asset(Site.address + "app/?v=123").data == Data("Editor".utf8))
    #expect(throws: (any Error).self) { try site.asset(Site.address + "app") }
    let wasm = try site.asset(Site.address + "app.wasm?v=123")
    #expect(wasm.name == "app.wasm" && wasm.type == "application/wasm")
    for request in ["https://elsewhere.invalid/", "https://shaker.test/app.wasm",
                    Site.address + "missing", Site.address + "../out.txt",
                    Site.address + "%2E%2E/out.txt", Site.address + "other"] {
        #expect(throws: (any Error).self) { try site.asset(request) }
    }
}
