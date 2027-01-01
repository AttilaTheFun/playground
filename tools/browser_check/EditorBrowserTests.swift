import Foundation
import Testing

/// Each test owns a fresh profile and downloads directory. Keep one
/// Chromium instance running at a time across all editor workflows.
@Suite(.serialized)
struct EditorBrowserTests {
    /// Run against the browser app before compiler staging. A project can be
    /// created, edited and reopened while the compiler is completely absent.
    @Test func quickOpenUsesNewTextBeforeTheNextFrame() throws {
        try withBrowserEditor { editor, _ in try editor.check() }
    }
}

func withBrowserEditor(_ body: (Editor, URL) throws -> Void) throws {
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
    // The first visit initializes the reactor and installs the bundled
    // projects. Keep the usual shorter waits for all later actions.
    let editor = Editor(page: page)
    try editor.wait(#"document.querySelector('[aria-label="Choose Product"]')"#,
                    for: "Examples package", timeout: 60)
    try body(editor, work)
    #expect(!page.loaded.contains { $0.hasPrefix("toolchain/") })
}

private extension Editor {
    func check() throws {
        // Collapse Examples so the new project's manifest is the only visible Package.swift.
        try click("span", text: "Examples")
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
