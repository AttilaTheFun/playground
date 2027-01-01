import Foundation
import ShakerMedia
import Testing

@Test func resynthesizeAWAVWithoutImportingOrChangingIt() throws {
    try withBrowserEditor { editor, work in
        let file = work.appendingPathComponent("Diagnostic.wav")
        // A steady off-bin tone, over the 64 KiB Swift embedding limit.
        let values = (0..<37_001).map { frame in
            Int16(17_000 * sin(2 * Double.pi * 436.29 * Double(frame) / 44_100))
        }
        let data = try PCMBuffer(sampleRate: 44_100, channels: 1, samples: values).wav()
        try data.write(to: file)
        try editor.checkAnalysis(file)
        #expect(try Data(contentsOf: file) == data)
    }
}

private extension Editor {
    /// Hold a real result at the worker boundary until cancellation. Waiting
    /// for it also lets Chromium finish fetching both worker scripts.
    func holdAudioWorker() throws {
        _ = try page.evaluate(#"""
            (() => {
                const send = Worker.prototype.postMessage;
                window.audioProbe = {held: false, terminated: false};
                Worker.prototype.postMessage = function(message, ...rest) {
                    if (message?.module instanceof WebAssembly.Module && typeof message.input === 'string'
                        && JSON.parse(message.input).analyze) {
                        Worker.prototype.postMessage = send;
                        const receive = this.onmessage;
                        const end = this.terminate;
                        this.onmessage = event => {
                            if (!JSON.parse(event.data)?.analyzed) throw Error("Expected an audio analysis");
                            this.terminate = () => {
                                this.terminate = end;
                                end.call(this);
                                // Replay a late delivery to the old owner.
                                receive.call(this, event);
                                window.audioProbe.terminated = true;
                            };
                            window.audioProbe.held = true;
                        };
                    }
                    return send.call(this, message, ...rest);
                };
                return true;
            })()
            """#)
    }

    /// Keep a preview and all three analysis requests in one JS turn.
    /// Cancellation from Swift cannot arrive until that turn has ended.
    func checkRapidSwitching(source: String, wav: Data) throws {
        let statuses = try page.evaluate("""
            (async () => {
                const picker = (await import("./folder_picker.js")).createFolderPicker();
                const render = {source: \(try literal(source))};
                const wav = \(try literal(wav.base64EncodedString()));
                async function invoke(id, job, preview) {
                    try {
                        const result = await picker.processAudio(id, JSON.stringify(job), preview);
                        return Object.keys(JSON.parse(result))[0];
                    } catch (error) {
                        if (error.message !== "Audio processing stopped") throw error;
                        return "stopped";
                    }
                }
                const Original = window.Worker;
                let started = 0;
                window.Worker = class extends Original {
                    constructor(url, options) {
                        super(url, options);
                        if (new URL(url, location.href).pathname.endsWith("/audio_worker.js")) started++;
                    }
                };
                try {
                    const jobs = [invoke("preview", {render}, true)];
                    for (const detail of ["compact", "balanced", "detailed"]) {
                        jobs.push(invoke(detail, {analyze: {wav, detail}}, false));
                    }
                    picker.cancelAudio("compact");
                    picker.cancelAudio("balanced");
                    const before = started;
                    const results = await Promise.all(jobs);
                    // Page teardown can also happen before a cached module's
                    // promise resumes. Neither kind of job should start.
                    const pending = [
                        invoke("preview", {render}, true),
                        invoke("compact", {analyze: {wav, detail: "compact"}}, false),
                    ];
                    window.dispatchEvent(new PageTransitionEvent("pagehide"));
                    return {results, hidden: await Promise.all(pending), before, started};
                } finally {
                    window.Worker = Original;
                }
            })()
            """)
        let report = try #require(statuses as? [String: Any])
        #expect(report["results"] as? [String] == ["rendered", "stopped", "stopped", "analyzed"])
        #expect(report["hidden"] as? [String] == ["stopped", "stopped"])
        #expect(report["before"] as? Int == 0)
        #expect(report["started"] as? Int == 2)
    }

    func chooseWAV(_ file: URL) throws {
        try page.send("Page.setInterceptFileChooserDialog", ["enabled": true])
        try click("button,span", text: "Analyze WAV…")
        let document = try page.send("DOM.getDocument")
        let root = try #require(document["root"] as? [String: Any])
        let id = try #require(root["nodeId"] as? Int)
        let input = try page.send("DOM.querySelector", ["nodeId": id, "selector": "input[type=file]"])
        let node = try #require(input["nodeId"] as? Int)
        try #require(node != 0)
        try page.send("DOM.setFileInputFiles", ["nodeId": node, "files": [file.path]])
        try page.send("Page.setInterceptFileChooserDialog", ["enabled": false])
    }

    func checkAnalysis(_ file: URL) throws {
        let code = #"document.querySelector('textarea[aria-label="Code"]')?.value"#
        let chime = #"[data-testid^="content-"] span, [data-testid^="content-"] div"#
        try wait(#"document.querySelector('[aria-label="Choose Product"]')"#, for: "Examples package")
        try click(#"[aria-label="Project Options"]"#)
        try click("span,button", text: "New Project…")
        try click(#"input[placeholder="Untitled"]"#)
        try page.send("Input.insertText", ["text": "Sound Lab"])
        try click("span,button", text: "Creative Album with Swift Source")
        try click("button:enabled", text: "Create")
        try click(chime, text: "Chime")
        try wait("\(code)?.includes('Chime.wav')", for: "linked sample")
        let original = try #require(page.evaluate(code) as? String)
        #expect(!page.loaded.contains("audio.wasm"))
        let ready = #"document.querySelector('[data-testid="audio-use-synth"]')"#
        try holdAudioWorker()
        try click("button,span", text: "Analyze Current Input")
        try wait("window.audioProbe.held && !(\(ready))", for: "pending analysis", timeout: 35)
        try click(#"[data-testid="audio-cancel-analysis"]"#)
        try wait("window.audioProbe.terminated && \(code) === \(try literal(original))", for: "worker stopped")
        try click("button,span", text: "Analyze Current Input")
        try wait(ready, for: "review of the existing input", timeout: 35)
        #expect(page.loaded.contains("audio.wasm"))
        try click(#"[data-testid="audio-cancel-analysis"]"#)
        try wait("!(\(ready)) && \(code) === \(try literal(original))", for: "cancel without editing")
        try chooseWAV(file)
        try wait("\(ready) && document.body.innerText.includes('1 tone')", for: "WAV review")
        try holdAudioWorker()
        try wait(#"document.body.innerText.includes("waveform match") || document.body.innerText.includes("Every sample matches")"#, for: "score")
        let size = #"document.querySelector('[data-testid="audio-source-size"]')"#
        try wait("\(size)?.innerText.includes('% of decoded PCM')", for: "standalone Swift size")
        try click("button,span", text: "Detailed")
        try wait("window.audioProbe.held && !(\(ready)) && !(\(size))", for: "hiding the previous result")
        try click("button,span", text: "Balanced")
        try wait("window.audioProbe.terminated && \(ready)", for: "replacing the pending detail level")
        #expect(try page.evaluate(code) as? String == original)
        // A previous recording must not supply the waveform of the new file.
        // The constant-amplitude probe fills just over half the graph.
        try wait(#"""
            [...document.querySelectorAll('svg path')].some(path => {
                const h = Array.from(path.getAttribute('d').matchAll(/ v ([0-9.]+)/g), m => Number(m[1]));
                return h.length === 512 && h[200] > 0.5 && h[460] > 0.5;
            })
            """#, for: "new sample waveform")
        try click("span,button", text: "Original")
        try click("span,button", text: "Synth")
        try click(#"[data-testid="audio-use-synth"]"#)
        try wait("\(code)?.includes('.synthesized(')", for: "editable sound")
        let edited = try #require(page.evaluate(code) as? String)
        guard case .audio(let recipe) = try MediaDocument(swiftSource: edited),
              case .synthesized(let synth) = recipe.source else { throw Failure("Expected synthesized Swift") }
        let first = try #require(synth.partials.first)
        #expect(synth.partials.count == 1 && abs(first.frequency - 436.29) < 0.01)
        #expect(recipe.effects == [.gain(0.8), .fadeOut(0.55)])
        #expect(recipe.resourcePaths.isEmpty && !edited.contains("base64") && !edited.contains(file.lastPathComponent))
        try wait("document.body.innerText.includes('Download WAV')", for: "initial synth render")
        try click(#"[aria-label="Undo"]"#)
        try wait("\(code) === \(try literal(original))", for: "Undo restoring resource")
        try click(#"[aria-label="Redo"]"#)
        try wait("\(code) === \(try literal(edited))", for: "Redo restoring synth")
        try wait("document.body.innerText.includes('Download WAV')", for: "synth render")
        try click(#"[data-testid="audio-export-swift"]"#)
        try click(#"[data-testid="audio-save-swift"]"#)
        let function = file.deletingLastPathComponent().appendingPathComponent("makeSample.swift")
        let deadline = Date(timeIntervalSinceNow: 10)
        while !FileManager.default.fileExists(atPath: function.path) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        let exported = try String(contentsOf: function, encoding: .utf8)
        #expect(exported == (try recipe.swiftFactory(named: "Sample")))
        #expect(try page.evaluate(code) as? String == edited)
        try holdAudioWorker()
        try chooseWAV(file)
        try wait("window.audioProbe.held", for: "pending replacement")
        try click(#"[aria-label="Undo"]"#)
        try wait("window.audioProbe.terminated && !(\(ready)) && \(code) === \(try literal(original))",
                 for: "Undo invalidating an analysis")
        try click(#"[aria-label="Redo"]"#)
        try wait("\(code) === \(try literal(edited)) && document.body.innerText.includes('Download WAV')",
                 for: "Redo after a discarded analysis")
        try click("button,span", text: "Square")
        try wait("\(code)?.includes('wave: .square')", for: "changing the oscillator")
        let square = try #require(page.evaluate(code) as? String)
        guard case .audio(let changed) = try MediaDocument(swiftSource: square),
              case .synthesized(let patch) = changed.source else { throw Failure("Expected a square oscillator") }
        #expect(patch.partials.first?.wave == .square && changed.effects == recipe.effects)
        try click(#"[aria-label="Undo"]"#)
        try wait("\(code) === \(try literal(edited))", for: "restoring the original oscillator")
        try click(#"[data-testid="close-editor"]"#)
        _ = try page.evaluate("window.beforeReload = true")
        try page.send("Page.reload")
        try wait("!window.beforeReload && !!document.querySelector('[aria-label=\"Project Options\"]')",
                 for: "restoring the album", timeout: 35)
        try click(chime, text: "Chime")
        try wait("\(code) === \(try literal(edited)) && document.body.innerText.includes('Download WAV')",
                 for: "playing from synthesized Swift after reload", timeout: 35)
        try checkRapidSwitching(source: edited, wav: Data(contentsOf: file))
    }
}
