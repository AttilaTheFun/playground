import Foundation
import Testing

/// Run against the browser app before compiler staging. A project can be
/// created, edited and reopened while the compiler is completely absent.
@Test func quickOpenUsesNewTextBeforeTheNextFrame() throws {
    let env = ProcessInfo.processInfo.environment
    let runfiles = try #require(env["TEST_SRCDIR"])
    let workspace = try #require(env["TEST_WORKSPACE"])
    let source = URL(fileURLWithPath: runfiles).appendingPathComponent(workspace)
        .appendingPathComponent("web/shaker_web_application/shaker_web_application_site")
    // Keep the profile socket below Linux's path length limit.
    let work = URL(fileURLWithPath: "/tmp/editor-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: work) }
    let site = Site(root: work.appendingPathComponent("site"))
    try stageSite(from: source, to: site.root)
    // The worker probes this one URL on launch even without a Run request.
    let page = try Chrome(path: Chrome.executable(), site: site, work: work,
                          missing: [Site.address + "toolchain/manifest.json"])
    defer { page.close() }
    try page.open(downloads: work)
    try page.send("Emulation.setDeviceMetricsOverride", [
        "width": 1280, "height": 800, "deviceScaleFactor": 1, "mobile": false,
    ])
    try page.send("Page.navigate", ["url": Site.address])
    try Editor(page: page).check()
    #expect(!page.loaded.contains { $0.hasPrefix("toolchain/") })
}

private struct Editor {
    let page: Chrome

    private func wait(_ expression: String, for step: String) throws {
        let deadline = Date().addingTimeInterval(15)
        repeat {
            if try page.evaluate("Boolean(\(expression))") as? Bool == true { return }
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < deadline
        throw Failure("Editor timed out during \(step)")
    }

    private func click(_ selector: String, text: String? = nil) throws {
        let match = text.map { " && e.textContent.trim() === '\($0)'" } ?? ""
        let target = "Array.from(document.querySelectorAll('\(selector)')).find(e => e.getClientRects().length\(match))"
        try wait(target, for: text ?? selector)
        let position = try page.evaluate("""
            (() => {
                const target = \(target);
                target.scrollIntoView({block:'nearest'});
                const r = target.getBoundingClientRect();
                return [r.x + r.width/2, r.y + r.height/2];
            })()
            """)
        let xy = try #require(position as? [Double])
        for type in ["mousePressed", "mouseReleased"] {
            try page.send("Input.dispatchMouseEvent", [
                "type": type, "button": "left", "clickCount": 1, "x": xy[0], "y": xy[1],
            ])
        }
    }

    func check() throws {
        try click(#"[aria-label="Project Options"]"#)
        try click("span", text: "New Project…")
        try click(#"input[placeholder="Untitled"]"#)
        try page.send("Input.insertText", ["text": "Field notes"])
        try click("button:enabled", text: "Create")
        let code = #"document.querySelector('textarea[aria-label="Code"]')?.value"#
        try wait("\(code)?.includes('@main')", for: "new app")
        try click(#"textarea[aria-label="Code"]"#)
        try page.send("Input.insertText", ["text": "/* autosave check */"])
        try wait("\(code)?.includes('autosave check')", for: "source edit")
        try click(#"[data-testid="swift-file-Package.swift"]"#)
        try wait("\(code)?.includes('import PackageDescription')", for: "manifest")
        try click(#"[aria-label="Open Quickly"]"#)
        let field = #"document.querySelector('input[placeholder="Find a file"]')"#
        try wait(field, for: "Quick Open")
        // Deliver both events in one turn. The empty query's first result
        // is Package.swift. It must never win over the new query.
        _ = try page.evaluate("""
            (() => {
                const input = \(field);
                input.focus();
                input.value = "App.swift";
                input.dispatchEvent(new Event("input", {bubbles:true}));
                input.dispatchEvent(new KeyboardEvent("keydown", {
                    key:"Enter", code:"Enter", bubbles:true, cancelable:true
                }));
            })()
            """)
        try wait("!\(field) && \(code)?.includes('autosave check')", for: "Return selecting the edited app")
        _ = try page.evaluate("window.beforeReload = true")
        try page.send("Page.reload")
        try wait("!window.beforeReload && \(code)?.includes('autosave check')", for: "relaunch with edited source")
    }
}
