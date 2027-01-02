import Foundation
import Testing

struct OfficeBrowser {
    let editor: Editor
    let work: URL
    let owner: String
    let entry: String
    var page: Chrome { editor.page }

    func control(_ key: String) -> String { "[data-testid='\(owner)-\(key)']" }
    func hit(_ key: String) throws { try editor.click(control(key)) }
    func node(_ key: String) -> String { "document.querySelector(\"\(control(key))\")" }

    func create(_ template: String, named name: String, ready: String = "files") throws {
        try editor.click(#"[aria-label="Project Options"]"#)
        try editor.click("span,button", text: "New Project…")
        try editor.click(#"input[placeholder="Untitled"]"#)
        try page.send("Input.insertText", ["text": name])
        try editor.click("span,button", text: template)
        try editor.click("button:enabled", text: "Create")
        try open(ready: ready)
    }

    private func open(ready: String = "files") throws {
        try editor.click(#"[data-testid^="content-"] span, [data-testid^="content-"] div"#, text: entry)
        try editor.wait(node(ready), for: "\(entry) toolbar")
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

    func files(_ suffix: String) throws {
        let button = node("import-" + suffix)
        if try page.evaluate("!!\(button)") as? Bool != true { try hit("files") }
        try editor.wait(button, for: "\(suffix) importer")
    }

    func choose(_ file: URL) throws {
        let suffix = file.pathExtension
        try files(suffix)
        try selectFile(file) { try hit("import-" + suffix) }
        try editor.wait(node("review"), for: "\(suffix) import review")
    }

    func selectFile(_ file: URL, opening picker: () throws -> Void) throws {
        try page.send("Page.setInterceptFileChooserDialog", ["enabled": true])
        defer { _ = try? page.send("Page.setInterceptFileChooserDialog", ["enabled": false]) }
        try picker()
        let document = try page.send("DOM.getDocument")
        let root = try #require(document["root"] as? [String: Any])
        let id = try #require(root["nodeId"] as? Int)
        let field = try page.send("DOM.querySelector", ["nodeId": id, "selector": "input[type=file]"])
        let input = try #require(field["nodeId"] as? Int)
        try #require(input != 0)
        try page.send("DOM.setFileInputFiles", ["nodeId": input, "files": [file.path]])
    }

    func download(_ filename: String) throws -> Data {
        let url = work.appendingPathComponent(filename)
        try #require(!FileManager.default.fileExists(atPath: url.path))
        try hit("export-" + url.pathExtension)
        let deadline = Date(timeIntervalSinceNow: 15)
        while !FileManager.default.fileExists(atPath: url.path) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        return try Data(contentsOf: url)
    }

    func undo() throws { try editor.click(#"[aria-label="Undo"]"#) }
    func redo() throws { try editor.click(#"[aria-label="Redo"]"#) }
}
