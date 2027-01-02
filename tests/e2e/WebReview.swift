import Foundation

/// Capture the packaged homepage and editor through the same private DevTools
/// pipe as the browser checks. Each viewport starts with an empty profile.
/// Run via tools/proof/proof.py web --here --from <apps> --review <folder>.
@main
enum WebReview {
    struct Cell: Encodable {
        let name, device, orientation: String
        var shots: [[String]] = []
    }

    static func main() {
        do {
            guard CommandLine.arguments.count == 3 else {
                throw Failure("Usage: web-review <combined site directory> <review directory>")
            }
            let site = Site(root: URL(fileURLWithPath: CommandLine.arguments[1]), mount: .combined)
            let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            var cells = [Cell]()
            for (device, width, height, orientation) in [("desktop", 1280, 800, "landscape"),
                                                        ("phone", 390, 844, "portrait")] {
                var cell = Cell(name: "web-home-\(device)", device: "Chrome (\(device) width)", orientation: orientation)
                for scheme in ["light", "dark"] {
                    try session(site, width: width, height: height, scheme: scheme) { editor in
                        try editor.page.send("Page.navigate", ["url": Site.home])
                        let ready = """
                            window.__isoLastTree && document.body.innerText.includes('Open Shaker') &&
                            [...document.images].some(i => i.src.includes('meridian.webp') && i.naturalWidth > 0)
                            """
                        try editor.wait(ready, for: "homepage \(device) \(scheme)", timeout: 60)
                        Thread.sleep(forTimeInterval: 0.5)
                        try editor.capture("homepage-\(scheme)", "Shaker homepage, \(device), \(scheme)",
                                           when: ready, in: output, cell: &cell)
                    }
                }
                cells.append(cell)
            }
            var app = Cell(name: "web-shaker", device: "Chrome (desktop width)", orientation: "landscape")
            try session(site, width: 1280, height: 800, scheme: "light") { editor in
                try editor.exercise(in: output, cell: &app)
            }
            cells.append(app)
            print(String(decoding: try JSONEncoder().encode(cells), as: UTF8.self))
        } catch {
            FileHandle.standardError.write(Data("Web review failed. \(error)\n".utf8))
            exit(1)
        }
    }

    static func session(_ site: Site, width: Int, height: Int, scheme: String,
                        body: (Editor) throws -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        let files = FileManager.default
        let work = URL(fileURLWithPath: "/tmp/web-review-\(UUID().uuidString)")
        try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            // Chrome's network service can finish writing a profile just
            // after the main process exits. Give it time to release the tree.
            let deadline = Date().addingTimeInterval(5)
            while files.fileExists(atPath: work.path) {
                do { try files.removeItem(at: work) }
                catch {
                    guard Date() < deadline else {
                        FileHandle.standardError.write(Data("Could not remove \(work.path). \(error)\n".utf8))
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.1)
                }
            }
        }
        let path = try env["CDP_CHROME"] ?? Chrome.executable()
        let flags = ["--window-size=\(width),\(height)", "--use-mock-keychain", "--password-store=basic"]
            + (env["CDP_CHROME_FLAGS"] ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        let page = try Chrome(path: path, site: site, work: work, showScrollbars: true, arguments: flags)
        defer { page.close() }
        try page.open(downloads: work, touch: false)
        try page.send("Emulation.setDeviceMetricsOverride", [
            "width": width, "height": height, "deviceScaleFactor": 1, "mobile": false,
        ])
        try page.send("Emulation.setTimezoneOverride", ["timezoneId": "UTC"])
        try page.send("Emulation.setEmulatedMedia", ["features": [["name": "prefers-color-scheme", "value": scheme]]])
        try body(Editor(page: page))
    }
}

private extension Editor {
    func capture(_ slug: String, _ title: String, when condition: String, timeout: TimeInterval = 25,
                 in output: URL, cell: inout WebReview.Cell) throws {
        try wait(condition, for: slug, timeout: timeout)
        _ = try page.evaluate("""
            (async () => {
                await document.fonts.ready;
                await new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)));
            })()
            """)
        try wait(condition, for: slug, timeout: 25)
        let reply = try page.send("Page.captureScreenshot", ["format": "png"])
        guard let frame = reply["data"] as? String, let png = Data(base64Encoded: frame), !png.isEmpty else {
            throw Failure("Missing screenshot for \(title)")
        }
        let directory = output.appendingPathComponent("review-" + cell.name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let filename = slug + ".png"
        try png.write(to: directory.appendingPathComponent(filename), options: .atomic)
        cell.shots.append([title, filename])
        FileHandle.standardError.write(Data("Captured \(cell.name)/\(filename)\n".utf8))
    }

    @discardableResult
    func product(_ name: String, entry: String) throws -> String {
        try click("[data-testid=\"product-\(name)\"]", timeout: 25)
        let condition = """
            document.querySelector('[aria-label="Choose Product"]')?.innerText.trim() === \(try literal(name))
                && document.querySelector('textarea[aria-label="Code"]')?.value.includes(\(try literal(entry)))
            """
        try wait(condition, for: name + " entry", timeout: 25)
        return condition
    }

    func run(_ slug: String, _ title: String, markers: [String], in output: URL, cell: inout WebReview.Cell) throws {
        try click(#"[aria-label="Run Product"]"#, timeout: 25)
        // Only the running product can satisfy this check. Its source often
        // contains identical text while the compiler is still working.
        let running = """
            (() => {
                const host = document.querySelector('.run-host');
                if (host && document.querySelector('[aria-label="Stop"]')) {
                    return host.getClientRects().length && \(try literal(markers)).every(s => host.innerText.includes(s));
                }
                const body = document.body.innerText;
                if (body.includes("Build failed") || body.includes("The Swift compiler couldn’t load.")) {
                    throw Error(body.slice(-520));
                }
            })()
            """
        try capture(slug, title, when: running, timeout: 180, in: output, cell: &cell)
        try click(#"[aria-label="Stop"]"#, timeout: 25)
        try wait(#"!document.querySelector('.run-host') && !!document.querySelector('[aria-label="Run Product"]')"#,
                 for: "return to editor", timeout: 25)
    }

    func exercise(in output: URL, cell: inout WebReview.Cell) throws {
        try page.send("Page.navigate", ["url": Site.address + "?renderer=react&ISO_SHAKER_CANNED_NETWORK=1"])
        try capture("projects", "Projects", when: """
            !!document.querySelector('[data-testid="product-2048"]')
                && !!document.querySelector('[data-testid="product-Pokedex"]')
                && document.querySelector('textarea[aria-label="Code"]')?.value.includes('name: "Examples"')
            """, timeout: 90, in: output, cell: &cell)
        let entry = try product("2048", entry: "struct Game2048App")
        try click("span,div,button", text: "Files", timeout: 25)
        try click(#"[aria-label="Reveal in Sidebar"]"#, timeout: 25)
        let source = #"[data-testid="swift-file-Sources/Game2048/Game2048.swift"]"#
        try capture("project", "2048 selected in the Examples package",
                    when: entry + " && !!document.querySelector(\(try literal(source)))", in: output, cell: &cell)
        try click(source, timeout: 25)
        try capture("editor", "2048 source in the Swift editor",
                    when: #"document.querySelector('textarea[aria-label="Code"]')?.value.includes("struct Game2048Screen")"#,
                    in: output, cell: &cell)
        try run("game2048", "2048, built here and running", markers: ["SCORE", "BEST", "Swipe the board to merge tiles."],
                in: output, cell: &cell)
        try click("span,div,button", text: "Content", timeout: 25)
        try product("Pokedex", entry: "struct PokedexApp")
        try run("pokedex", "The Pokédex, built here and running", markers: ["Pokédex", "Bulbasaur", "Charmander"],
                in: output, cell: &cell)
        try click(#"[data-testid^="content-"] span, [data-testid^="content-"] div"#, text: "Living Room", timeout: 25)
        try capture("studio", "Living Room in 3D Studio", when: """
            !!document.querySelector('[data-testid="studio-object"]')
                && document.body.innerText.includes("read-only parts from a saved pose")
                && [...document.images].some(i => i.src.startsWith('blob:') && i.naturalWidth > 200
                    && i.naturalHeight > 200 && i.getClientRects().length)
            """, timeout: 45, in: output, cell: &cell)
        try click(#"[data-testid="close-editor"]"#, timeout: 25)
        try wait(#"!document.querySelector('[data-testid="close-editor"]')"#, for: "close Studio", timeout: 25)
        try tools(in: output, cell: &cell)
    }

    /// Use the resources shipped with a new Creative Album. Both pictures
    /// and the instrument must come from the completed transformations.
    func tools(in output: URL, cell: inout WebReview.Cell) throws {
        let contents = #"[data-testid^="content-"] span, [data-testid^="content-"] div"#
        try click(#"[aria-label="Project Options"]"#)
        try click("span,button", text: "New Project…")
        try click(#"input[placeholder="Untitled"]"#)
        try page.send("Input.insertText", ["text": "Studio"])
        try click("span,button", text: "Creative Album")
        try click("button:enabled", text: "Create")
        try click(contents, text: "Daybreak")
        try click(#"[data-testid="image-live-trace"]"#)
        try click("span,button", text: "Color")
        try capture("live-trace", "Live Trace compares Daybreak with its editable paths", when: """
            !!document.querySelector('[data-testid="trace-original"]')
                && !!document.querySelector('[data-testid="trace-output"]')
                && document.body.innerText.includes('Colors')
                && /paths · .*commands/.test(document.body.innerText)
            """, timeout: 45, in: output, cell: &cell)
        try click("span,button", text: "Cancel")
        try wait(#"!document.querySelector('[data-testid="trace-output"]')"#, for: "close trace")
        try click(#"[data-testid="close-editor"]"#)
        try click(contents, text: "Chime")
        try click(#"[data-testid="audio-analyze-input"]"#)
        let finished = """
            !!document.querySelector('[data-testid="audio-waveform-match"]')
                && !!document.querySelector('[data-testid="audio-use-synth"]')
                && !!document.querySelector('[data-testid="audition-waveform"]')
            """
        try wait(finished, for: "initial note", timeout: 45)
        try click("button,span", text: "Balanced")
        try wait(finished + """
                && !!document.querySelector('[data-testid="audition-version-2"]')
            """, for: "balanced reconstruction", timeout: 45)
        try click("button,span", text: "Detailed")
        try capture("reconstruction", "Chime reconstructed from a WAV", when: finished + """
                && !!document.querySelector('[data-testid="audition-version-3"]')
                && document.body.innerText.includes('%')
            """, timeout: 45, in: output, cell: &cell)
        try click(#"[data-testid="audio-instrument"]"#)
        try wait("""
            !!document.querySelector('[data-testid="piano-root"]')
                && !!document.querySelector('[data-testid="take-state"]')
                && !!document.querySelector('[data-testid="piano-key-KeyA"]')
                && !document.querySelector('[data-testid="piano-error"]')
            """, for: "tuning the reconstructed sound", timeout: 45)

        func press(_ letter: String, down: Bool) throws {
            try page.send("Input.dispatchKeyEvent", [
                "type": down ? "rawKeyDown" : "keyUp",
                "code": "Key" + letter.uppercased(), "key": letter,
            ])
        }
        let state = #"document.querySelector('[data-testid="take-state"]')?.innerText"#
        let notes = #"document.querySelector('[data-testid="piano-notes"]')?.innerText"#
        let chord = ["a", "d", "g"]
        try press("r", down: true)
        try press("r", down: false)
        try wait("\(state) === 'Ready'", for: "arming the recorder")
        for key in chord { try press(key, down: true) }
        try wait("\(state) === 'Recording' && ['C4','E4','G4'].every(note => \(notes)?.includes(note))",
                 for: "the held chord")
        for key in chord { try press(key, down: false) }
        try press("r", down: true)
        try press("r", down: false)
        try wait("\(state) === 'Take' && !\(notes)?.includes('C4')", for: "finishing the take")
        try capture("keyboard", "A chord recorded with the reconstructed sound", when: """
            document.querySelector('[data-testid="take-time"]')?.innerText.includes('3 notes')
                && !document.querySelector('[data-testid="piano-error"]')
            """, in: output, cell: &cell)
    }
}
