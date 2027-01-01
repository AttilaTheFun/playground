import Foundation
import Testing

/// Each workflow uses its own profile, downloads and local database. Keep
/// Office at one concurrent Chromium instance as we add more editors.
@Suite(.serialized)
struct OfficeBrowserTests {}

struct OfficeBrowser {
    let editor: Editor
    let work: URL
    let owner: String
    let entry: String
    var page: Chrome { editor.page }

    func control(_ key: String) -> String { "[data-testid='\(owner)-\(key)']" }
    func hit(_ key: String) throws { try editor.click(control(key)) }
    func node(_ key: String) -> String { "document.querySelector(\"\(control(key))\")" }

    func create(_ template: String, named name: String) throws {
        try editor.wait(#"document.querySelector('[aria-label="Choose Product"]')"#, for: "starter package")
        try editor.click(#"[aria-label="Project Options"]"#)
        try editor.click("span,button", text: "New Project…")
        try editor.click(#"input[placeholder="Untitled"]"#)
        try page.send("Input.insertText", ["text": name])
        try editor.click("span,button", text: template)
        try editor.click("button:enabled", text: "Create")
        try open()
    }

    private func open() throws {
        try editor.click(#"[data-testid^="content-"] span, [data-testid^="content-"] div"#, text: entry)
        try editor.wait(node("present"), for: "\(entry) toolbar")
    }

    func reopen() throws {
        try editor.click(#"[data-testid="close-editor"]"#)
        try editor.wait(#"!document.querySelector('[data-testid="close-editor"]')"#, for: "editor to close")
        _ = try page.evaluate("window.beforeReload = true")
        try page.send("Page.reload")
        try editor.wait(#"!window.beforeReload && document.querySelector('[aria-label="Project Options"]')"#,
                        for: "reloaded project", timeout: 35)
        try open()
    }

    /// Observe the app's actual IndexedDB transaction. Receiving the value
    /// on completion makes reload safe without a guessed autosave delay.
    func observeSaves() throws {
        _ = try page.evaluate("""
            (() => {
                window.savedSources = [];
                const put = IDBObjectStore.prototype.put;
                IDBObjectStore.prototype.put = function(value, key) {
                    if (this.name === 'sources' && Array.isArray(key)) {
                        this.transaction.addEventListener('complete', () => window.savedSources.push(value));
                    }
                    return put.apply(this, arguments);
                };
                return true;
            })()
            """)
    }

    func saved(_ count: Int) throws -> String {
        try editor.wait("window.savedSources.length >= \(count)", for: "\(entry) save \(count)")
        let sources = try #require(try page.evaluate("window.savedSources") as? [String])
        try #require(sources.count == count)
        return try #require(sources.last)
    }

    func undo() throws { try editor.click(#"[aria-label="Undo"]"#) }
    func redo() throws { try editor.click(#"[aria-label="Redo"]"#) }
}
