import Foundation
import Testing

private let site = URL(fileURLWithPath: "web/splash_web_application/site", isDirectory: true)

@Test func orbitHasItsOwnGuideAndPlayer() throws {
    func page(_ path: String) throws -> String {
        try String(contentsOf: site.appendingPathComponent(path + "index.html"), encoding: .utf8)
    }

    for path in ["examples/", "examples/browse/"] {
        let menu = try page(path)
        #expect(menu.contains(#"href="./examples/orbit/""#))
        #expect(menu.contains(#"href="./examples/slalom/""#))
    }
    // A release can be hosted under a prefix. The guide's link must stay
    // relative to the base generated for this two-level page.
    let guide = try page("examples/orbit/")
    #expect(guide.contains(#"<base href="../../">"#))
    #expect(guide.contains(#"href="./orbit/""#))
    for action in ["Play Orbit", "Gravity.swift", "Copy link", "Swift ZIP"] {
        #expect(guide.contains(action))
    }
    let home = try page("")
    #expect(home.contains(#"href="./orbit/""#) && home.contains("Play Orbit"))
    #expect(home.contains(#"href="./play/""#) && home.contains("Play Slalom"))
    #expect(home.contains(#"href="./examples/orbit/""#))
    #expect(home.contains(#"src="./assets/orbit.webp""#))
    #expect(home.contains(#"aria-label="Orbit’s little astronaut waves"#))
    let still = site.appendingPathComponent("assets/orbit.webp")
    #expect(try Data(contentsOf: still).count == 115_840)
    let player = try page("orbit/")
    #expect(player.contains("Orbit · The Lost Chord"))
    // A subdirectory install has no control over the host's /favicon.ico.
    #expect(player.contains(#"<link rel="icon" type="image/svg+xml" href="data:image/svg+xml,"#))
    #expect(player.contains(#"<meta name="shaker-editor" content="../app/">"#))
    #expect(try page("app/").contains(#"<meta name="shaker-orbit" content="../orbit/">"#))
    for asset in ["app.wasm", "ftls.wasm", "assets/OrbitSource.json"] {
        #expect(!home.contains("orbit/" + asset))
        #expect(!guide.contains("orbit/" + asset))
        let url = site.appendingPathComponent("orbit/" + asset)
        #expect(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 > 0)
    }
}
