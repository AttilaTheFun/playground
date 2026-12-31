import Foundation
import Testing

/// Exercise the release tree with no Swift SDK staged for the general editor.
/// The embedded Orbit player brings its own compiler for Gravity.swift.
@Test func orbitHandoffRequiresConsentAndRunsTheEditedPackage() throws {
    let env = ProcessInfo.processInfo.environment
    let runfiles = try #require(env["TEST_SRCDIR"])
    let workspace = try #require(env["TEST_WORKSPACE"])
    let source = URL(fileURLWithPath: runfiles).appendingPathComponent(workspace)
        .appendingPathComponent("web/splash_web_application/site")
    let work = URL(fileURLWithPath: "/tmp/orbit-handoff-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: work) }
    let site = Site(root: work.appendingPathComponent("site"))
    try FileManager.default.createDirectory(at: site.root, withIntermediateDirectories: false)
    for name in ["app", "orbit"] {
        try stageSite(from: source.appendingPathComponent(name), to: site.root.appendingPathComponent(name))
    }
    let app = Site.address + "app/"
    let page = try Chrome(path: Chrome.executable(), site: site, work: work,
                          missing: [app + "toolchain/manifest.json"])
    defer { page.close() }
    let editor = Editor(page: page)
    let remix = FlightRemix(source: """
        public func gravityV1(_ speed: Float, _ gravity: Float, _ energy: Float, _ airborne: Float) -> Float {
            return 4.0 * energy * airborne
        }

        """, tuning: [.init(property: .orbitRadius, value: 2.5)])
    let fragment = try #require(remix.fragment())
    let prompt = "document.body?.innerText.includes('Open Orbit in Shaker?')"
    let frame = #"document.querySelector('.run-host iframe[title="Orbit"]')"#
    let code = #"document.querySelector('textarea[aria-label="Code"]')"#
    let run = #"[aria-label="Run Product"]:not([aria-disabled="true"]):not(:disabled)"#

    // The link is removed from the address before consent. Neither display
    // nor cancellation should read the catalog or start the game.
    for choice in ["Cancel", "Create Copy"] {
        try page.open(downloads: work)
        try page.send("Emulation.setDeviceMetricsOverride", [
            "width": 1280, "height": 800, "deviceScaleFactor": 1, "mobile": false,
        ])
        try page.send("Page.navigate", ["url": app + fragment])
        try editor.wait(prompt, for: "Orbit copy prompt", timeout: 45)
        #expect(try page.evaluate("location.hash === '' && !\(frame)") as? Bool == true)
        #expect(!page.loaded.contains { $0.hasPrefix("orbit/") })
        try editor.click(#"[role="alertdialog"] :is(button, [role="button"], span)"#, text: choice)
        try editor.wait("!\(prompt)", for: "dismiss \(choice)")
        if choice == "Cancel" {
            #expect(!page.loaded.contains { $0.hasPrefix("orbit/") })
        }
    }

    try editor.wait("\(code)?.value.includes('gravityV1')", for: "Gravity.swift")
    let swift = try #require(try page.evaluate("\(code).value") as? String)
    #expect(swift.utf8.elementsEqual(remix.source.utf8))
    #expect(page.loaded.contains("orbit/assets/OrbitSource.json"))
    #expect(!page.loaded.contains("orbit/app.wasm"))
    try editor.click(run)

    let player = Editor(page: page, document: "\(frame)?.contentDocument")
    let hud = "\(player.document)?.body?.innerText"
    // The review panel is drawn before the catalog finishes loading. Its
    // Play button becomes active only when the Swift source is ready.
    try player.wait("\(hud)?.includes('Review this remix before running its Swift.')",
                    for: "review in packaged Orbit", timeout: 45)
    #expect(try page.evaluate("\(frame).src") as? String == Site.address + "orbit/" + fragment)
    #expect(page.loaded.contains("orbit/app.wasm"))
    #expect(!page.loaded.contains("orbit/ftls.wasm"))
    try player.click("span", text: "Play remix")
    do {
        try player.wait("\(hud)?.includes('Edit') && !\(hud)?.includes('Play remix')", for: "remix flight", timeout: 45)
    } catch {
        let message = try page.evaluate("\(hud)?.slice(-280)") as? String ?? "Missing player"
        throw Failure("\(error). Last frame: \(message)")
    }
    #expect(page.loaded.contains("orbit/ftls.wasm"))
    try player.click("span", text: "Edit")
    try player.wait("\(hud)?.includes('2.5 m')", for: "remixed orbit radius")
    try player.click("span", text: "Swift")
    try player.wait("\(hud)?.includes('Copy link')", for: "embedded Swift panel")
    #expect(try page.evaluate("!\(hud).includes('Open in Shaker')") as? Bool == true)

    // Both toggles used to remount the iframe and quietly throw away
    // this flight. A reload of the same URL would otherwise go unnoticed.
    _ = try page.evaluate("globalThis.flightDocument = \(player.document); true")
    try editor.click(#"[aria-label="Show Inspector"]"#)
    try editor.wait("document.body.innerText.includes('Run Log')", for: "flight inspector")
    try editor.click(#"[aria-label="Hide Inspector"]"#)
    try editor.wait("!document.body.innerText.includes('Run Log')", for: "close flight inspector")
    #expect(try page.evaluate("globalThis.flightDocument === \(player.document)") as? Bool == true)
    try editor.click(#"[aria-label="Stop"]"#)
    try editor.wait("!\(frame) && \(code)?.value.includes('gravityV1')", for: "Stop returning to Gravity.swift")

    // Editing any other file must yield a diagnostic, never a stock launch.
    try editor.click(#"[data-testid="swift-file-Orbit/SolarSystem.swift"]"#)
    try editor.wait("\(code)?.value.includes('struct SolarSystem')", for: "SolarSystem.swift")
    try editor.click(#"textarea[aria-label="Code"]"#)
    try page.send("Input.insertText", ["text": "/* structural edit */"])
    try editor.wait("\(code)?.value.includes('structural edit')", for: "edited system")
    // Switching files waits for the prior save. DOM text alone can be
    // ahead of both the Swift binding and the disabled state of Run.
    try editor.click(#"[data-testid="swift-file-Orbit/Abilities/Gravity.swift"]"#)
    try editor.wait("\(code)?.value.includes('gravityV1')", for: "saved companion edit")
    try editor.click(run)
    try editor.wait("document.body.innerText.includes('Orbit links cannot include edits to Orbit/SolarSystem.swift')",
                    for: "unsupported source diagnostic")
    #expect(try page.evaluate("!\(frame)") as? Bool == true)
    #expect(!page.loaded.contains { $0.hasPrefix("app/toolchain/") })
}
