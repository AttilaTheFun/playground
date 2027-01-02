import Foundation
import ShakerMedia
import Testing

extension EditorBrowserTests {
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
}

private extension Editor {
    /// Hold a real result at the worker boundary until cancellation. Waiting
    /// for it also lets Chromium finish fetching both worker scripts.
    func holdAudioWorker() throws {
        _ = try page.evaluate(#"""
            (() => {
                const send = Worker.prototype.postMessage;
                window.audioProbe = {held: false, terminated: false, progress: []};
                Worker.prototype.postMessage = function(message, ...rest) {
                    if (message?.module instanceof WebAssembly.Module && typeof message.input === 'string'
                        && JSON.parse(message.input).analyze) {
                        Worker.prototype.postMessage = send;
                        const receive = this.onmessage;
                        const end = this.terminate;
                        this.onmessage = event => {
                            if (Number.isFinite(event.data?.progress)) {
                                window.audioProbe.progress.push(event.data.progress);
                                return receive.call(this, event);
                            }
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

    /// Measure actual Web Audio scheduling. The audio clock advances while Swift
    /// redraws, so a switch based only on the last displayed frame loses time.
    private struct Voice: Decodable {
        let start, offset, rate: Double
        let stop: Double?
        let frames: Int
        let loop: Bool
    }

    func checkComparisonPlayback() throws {
        let waveform = #"[data-testid="audition-waveform"]"#
        let position = #"parseFloat(document.querySelector('[data-testid="audition-position"]')?.innerText)"#
        let loop = #"document.querySelector('[data-testid="audition-loop"]')?.innerText.startsWith('Loop ')"#
        try click(waveform)
        try wait("Math.abs(\(position) - 37001/44100/2) < 0.01 && !\(loop)", for: "seeking to the midpoint")

        // Select a quarter of the recording using the visible waveform's bounds.
        let bounds = try #require(page.evaluate("""
            (() => {
                const wave = document.querySelector('\(waveform)');
                wave.scrollIntoView({block: 'center'});
                const r = wave.getBoundingClientRect();
                return [r.x + r.width/4, r.x + r.width/2, r.y + r.height/2];
            })()
            """) as? [Double])
        try #require(bounds.count == 3 && bounds[1] > bounds[0])
        for type in ["mousePressed", "mouseMoved", "mouseReleased"] {
            try page.send("Input.dispatchMouseEvent", [
                "type": type, "button": "left", "buttons": type == "mouseReleased" ? 0 : 1,
                "x": type == "mousePressed" ? bounds[0] : bounds[1], "y": bounds[2], "clickCount": 1,
            ])
        }
        try wait("\(loop) && Math.abs(\(position) - 37001/44100/4) < 0.01", for: "loop from the dragged range")
        _ = try page.evaluate(#"""
            (() => {
                const proto = AudioBufferSourceNode.prototype;
                const start = proto.start, stop = proto.stop, send = Worker.prototype.postMessage;
                const voices = new Map();
                proto.start = function(when, offset) {
                    start.apply(this, arguments);
                    voices.set(this, {start: when, offset, rate: this.buffer.sampleRate,
                                      frames: this.buffer.length, loop: this.loop});
                    window.lastVoice = this;
                };
                proto.stop = function(when) {
                    stop.apply(this, arguments);
                    if (voices.has(this)) voices.get(this).stop = when;
                };
                window.audioJobs = 0;
                Worker.prototype.postMessage = function(message) {
                    if (message?.module instanceof WebAssembly.Module && typeof message.input === 'string'
                        && JSON.parse(message.input).analyze) window.audioJobs++;
                    return send.apply(this, arguments);
                };
                window.wraps = () => {
                    const node = window.lastVoice;
                    return node && (node.context.currentTime - voices.get(node).start) / node.buffer.duration;
                };
                window.finishVoices = () => {
                    proto.start = start; proto.stop = stop; Worker.prototype.postMessage = send;
                    return JSON.stringify([...voices.values()]);
                };
                return true;
            })()
            """#)
        try click(#"[data-testid="audition-restart"]"#)
        try wait("window.wraps() > 2", for: "two hardware loop wraps on a single source")
        // Switch using both the version rows and the Detail picker. A cached
        // analysis must keep the same transport and audio clock either way.
        for (index, name, picker) in [(0, "Original", false), (1, "Compact", false), (2, "Balanced", false),
                                      (1, "Compact", true), (2, "Balanced", true)] {
            let selector = "[data-testid=\"audition-version-\(index)\"]"
            if picker { try click("button[role=tab]", text: name) }
            else { try click(selector) }
            let row = "document.querySelector('\(selector)')"
            try wait("\(row)?.innerText.includes('\(name)') && \(row).getAttribute('aria-valuetext')?.startsWith('Selected') && \(loop)",
                     for: "switching to \(name) via \(picker ? "Detail" : "row") without clearing the loop")
        }
        try click(#"[data-testid="audition-play"]"#, text: "Pause")
        let json = try #require(page.evaluate("window.finishVoices()") as? String)
        let voices = try JSONDecoder().decode([Voice].self, from: Data(json.utf8))
        try #require(voices.count == 6)
        let first = voices[0]
        #expect(abs(first.frames - 37_001 / 4) < 441 && first.offset == 0)
        for (index, voice) in voices.enumerated() {
            #expect(voice.loop && voice.rate == 44_100 && voice.frames == first.frames)
            let stop = try #require(voice.stop)
            if index + 1 < voices.count {
                #expect(stop >= voices[index + 1].start)
            }
            let elapsed = (voice.start - first.start) * voice.rate
            let drift = (elapsed - voice.offset * voice.rate).remainder(dividingBy: Double(first.frames))
            #expect(abs(drift) < 1, "Lost \(drift) frames switching loop version \(index)")
        }
        #expect(try page.evaluate("window.audioJobs") as? Int == 0)
        try click(#"[data-testid="audition-clear"]"#)
        try wait("!\(loop)", for: "clearing the loop")
        try tapKey("ArrowLeft", shift: true)
        try wait(loop, for: "extending the loop by keyboard")
        try tapKey("Space", " ")
        let playing = #"document.querySelector('[data-testid="audition-play"]')?.innerText.includes('Pause')"#
        try wait(playing, for: "Space restarting playback")
        try tapKey("Space", " ", shift: true)
        try wait("!\(playing) && \(loop)", for: "Shift-Space stopping at the selected start")
        try tapKey("Space", " ")
        try wait(playing, for: "playing before window focus is lost")
        _ = try page.evaluate("window.dispatchEvent(new Event('blur'))")
        try wait("!\(playing) && \(loop)", for: "pausing without losing the selection on blur")
        try tapKey("Space", " ")
        try wait("\(playing) && window.lastVoice.context.state === 'running'", for: "resuming the hardware loop")
        _ = try page.evaluate("window.lastVoice.context.suspend()")
        try wait("!\(playing) && \(loop) && !document.querySelector('[data-testid=\"audition-error\"]')",
                 for: "pausing without losing the selection on audio interruption")
        _ = try page.evaluate("window.lastVoice.context.resume()")
        try wait("window.lastVoice.context.state === 'running'", for: "restoring the audio output")
        #expect(try page.evaluate("!\(playing) && \(loop)") as? Bool == true)
        try click(#"[data-testid="audition-clear"]"#)
    }

    func checkAnalysis(_ file: URL) throws {
        let code = #"document.querySelector('textarea[aria-label="Code"]')?.value"#
        let chime = #"[data-testid^="content-"] span, [data-testid^="content-"] div"#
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
        #expect(try page.evaluate("window.audioProbe.progress.at(-1) === 1") as? Bool == true)
        try click(#"[data-testid="audio-cancel-analysis"]"#)
        try wait("window.audioProbe.terminated && \(code) === \(try literal(original))", for: "worker stopped")
        try click("button,span", text: "Analyze Current Input")
        try wait(ready, for: "review of the existing input", timeout: 35)
        #expect(page.loaded.contains("audio.wasm"))
        try click(#"[data-testid="audio-cancel-analysis"]"#)
        try wait("!(\(ready)) && \(code) === \(try literal(original))", for: "cancel without editing")
        try checkLiveReconstruction(original: original, code: code)
        try chooseWAV(file)
        try wait("\(ready) && document.body.innerText.includes('1 tone')", for: "WAV review")
        try holdAudioWorker()
        try wait(#"/waveform match|Every sample matches/.test(document.querySelector('[data-testid="audio-waveform-match"]')?.innerText)"#, for: "score")
        let size = #"document.querySelector('[data-testid="audio-source-size"]')"#
        try wait("\(size)?.innerText.includes('% of decoded PCM')", for: "standalone Swift size")
        try click("button,span", text: "Detailed")
        try wait("window.audioProbe.held && !(\(ready)) && !(\(size))", for: "hiding the previous result")
        try click("button,span", text: "Balanced")
        try wait("window.audioProbe.terminated && \(ready)", for: "replacing the pending detail level")
        #expect(try page.evaluate(code) as? String == original)
        // A previous recording must not supply the waveform of the new file.
        // The original tone has a constant peak throughout the graph.
        try wait(#"""
            [...document.querySelectorAll('[data-testid="audition-waveform"] svg path')].some(path => {
                const h = Array.from(path.getAttribute('d').matchAll(/ v ([0-9.]+)/g), m => Number(m[1]));
                return h.length === 512 && h[200] > 0.9 && h[460] > 0.9;
            })
            """#, for: "new sample waveform")
        try checkComparisonPlayback()
        try checkPerformance(in: file.deletingLastPathComponent())
        #expect(try page.evaluate(code) as? String == original)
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
        try click(#"[data-testid="audio-play-keyboard"]"#)
        try wait(#"document.querySelector('[data-testid="take-time"]')?.innerText.includes('2 notes')"#,
                 for: "the same recording in the rendered instrument")
        try checkRecordingEnd()
        try click(#"[data-testid="audio-keyboard-done"]"#)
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
        try checkWorkerMedia()
        try checkRapidSwitching(source: edited, wav: Data(contentsOf: file))
    }
}

private extension Editor {
    func checkLiveReconstruction(original: String, code: String) throws {
        guard case .audio(let input) = try MediaDocument(swiftSource: original) else { throw Failure("Expected audio") }
        let compact = try MediaDocument.audio(input.reconstructing(.compact, at: 0)).swiftSource()
        let balanced = try MediaDocument.audio(input.reconstructing(.balanced, at: 0)).swiftSource()
        try click(#"[data-testid="audio-analyze-input"]"#)
        try click(#"[data-testid="audio-keep-live"]"#)
        try wait("\(code) === \(try literal(compact)) && document.body.innerText.includes('Download WAV')",
                 for: "keeping the WAV and downstream effects live")
        try checkWorkerFreeze(compact, code: code)
        try click(#"[data-testid="audio-reconstruct-0"]"#)
        try click("button[role=tab]", text: "Balanced")
        try click(#"[data-testid="audio-keep-live"]"#)
        try wait("\(code) === \(try literal(balanced)) && document.body.innerText.includes('Download WAV')",
                 for: "reconfiguring the same live effect")
        try click(#"[aria-label="Undo"]"#)
        try wait("\(code) === \(try literal(compact)) && document.body.innerText.includes('Download WAV')",
                 for: "undoing the configuration change")
        try click(#"[aria-label="Remove effect"]"#)
        try wait("\(code) === \(try literal(original))", for: "removing just the live effect")
    }

    func checkWorkerFreeze(_ live: String, code: String) throws {
        // A subsequent gain/fade must still render the entire chain in an
        // isolated worker. No analysis cache or file grants in that worker.
        _ = try page.evaluate(#"""
            (() => {
                const send = Worker.prototype.postMessage;
                window.freezeRenders = 0;
                Worker.prototype.postMessage = function(message, ...rest) {
                    if (message?.module instanceof WebAssembly.Module && typeof message.input === 'string') {
                        const source = JSON.parse(message.input).render?.source;
                        if (source?.includes('.reconstruct(') && !source.includes('.resource(')) {
                            window.freezeRenders++;
                            Worker.prototype.postMessage = send;
                            window.continueFreeze = () => send.call(this, message, ...rest);
                            return;
                        }
                    }
                    return send.call(this, message, ...rest);
                };
                return true;
            })()
            """#)
        try click("button,span", text: "Freeze")
        try wait("!!window.continueFreeze && document.body.innerText.includes('Freezing…')",
                 for: "visible progress while waiting for the worker")
        _ = try page.evaluate("window.continueFreeze(); true")
        try wait("window.freezeRenders === 1 && \(code)?.includes('frozen: .resource(')",
                 for: "worker writing the processed WAV", timeout: 35)
        try wait("!document.body.innerText.includes('Freezing…')", for: "finishing the freeze")
        try click(#"[aria-label="Undo"]"#)
        try wait("\(code) === \(try literal(live)) && document.body.innerText.includes('Download WAV')",
                 for: "Undo restoring the whole live chain")
    }

    func keyboardEvent(_ code: String, _ key: String, down: Bool, shift: Bool = false, repeatKey: Bool = false) throws {
        try page.send("Input.dispatchKeyEvent", [
            "type": down ? "rawKeyDown" : "keyUp", "key": key, "code": code,
            "modifiers": shift ? 8 : 0, "autoRepeat": repeatKey,
        ])
    }

    func tapKey(_ code: String, _ key: String? = nil, shift: Bool = false) throws {
        try keyboardEvent(code, key ?? code, down: true, shift: shift)
        try keyboardEvent(code, key ?? code, down: false, shift: shift)
    }

    func checkVersionBeforePlayback() throws {
        // Hold the keyboard in its not-ready state without racing tuning.
        // Selection should still work, including Original at index zero.
        _ = try page.evaluate(#"""
            (() => {
                const proto = BaseAudioContext.prototype, create = proto.createBuffer;
                window.restorePianoBuffers = () => { proto.createBuffer = create; };
                proto.createBuffer = function() { throw new Error("Unavailable test output"); };
            })()
            """#)
        defer { _ = try? page.evaluate("window.restorePianoBuffers()") }
        let picker = #"[...document.querySelectorAll('button[role=tab]')].some(b => b.innerText.trim() === 'Detailed')"#
        try wait(picker, for: "the unprepared Detailed option on the waveform")
        try click(#"[data-testid="audio-instrument"]"#)
        try wait(#"document.querySelector('[data-testid="piano-error"]')"#, for: "unavailable piano output")
        #expect(try page.evaluate(picker) as? Bool == false)
        try click(#"[data-testid="piano-version-0"]"#)
        try wait(#"document.querySelector('[data-testid="piano-version-0"]')?.getAttribute('aria-valuetext') === 'Selected'"#,
                 for: "selecting Original before the device is ready")
        try click(#"[data-testid="piano-version-2"]"#)
        try wait(#"document.querySelector('[data-testid="piano-version-2"]')?.getAttribute('aria-valuetext') === 'Selected'"#,
                 for: "selecting Balanced without a device")
        try click(#"[data-testid="audio-instrument"]"#)
        try wait(picker, for: "preparing more versions after leaving the keyboard")
    }

    func checkPerformance(in folder: URL) throws {
        try checkVersionBeforePlayback()
        try click(#"[data-testid="audio-instrument"]"#)
        let notes = #"document.querySelector('[data-testid="piano-notes"]')?.innerText"#
        let state = #"document.querySelector('[data-testid="take-state"]')?.innerText"#
        try wait(#"document.querySelector('[data-testid="piano-root"]')?.innerText === 'A4'"#,
                 for: "tuning the imported sample")
        _ = try page.evaluate(#"""
            (() => {
                const proto = AudioBufferSourceNode.prototype, start = proto.start;
                // Pin the clock used by Swift so slow CI cannot run past
                // a held note while clicking a version or reading the UI.
                const base = BaseAudioContext.prototype;
                const clock = Object.getOwnPropertyDescriptor(base, "currentTime");
                window.pianoTime = 0;
                Object.defineProperty(base, "currentTime", { ...clock, get: () => window.pianoTime });
                window.restorePianoClock = () => Object.defineProperty(base, "currentTime", clock);
                window.keysPlayed = [];
                window.offsets = [];
                proto.start = function() {
                    start.apply(this, arguments);
                    window.keysPlayed.push(this.playbackRate.value);
                    window.noteStart = arguments[0];
                    window.offsets.push(arguments[1] / this.playbackRate.value);
                    window.pianoContext = this.context;
                };
                window.finishPiano = () => { proto.start = start; window.restorePianoClock(); };
            })()
            """#)
        defer { _ = try? page.evaluate("window.finishPiano()") }
        try tapKey("Digit4", "4")
        try tapKey("KeyR", "r")
        try wait("\(state) === 'Ready'", for: "arming the recorder")
        try keyboardEvent("KeyA", "a", down: true)
        try keyboardEvent("KeyA", "a", down: true, repeatKey: true)
        try keyboardEvent("KeyW", "w", down: true)
        try wait("\(state) === 'Recording' && \(notes)?.includes('C4') && \(notes)?.includes('C♯4')",
                 for: "held white and black keys")
        let speeds = try #require(page.evaluate("window.keysPlayed") as? [Double])
        try #require(speeds.count == 2)
        for i in speeds.indices {
            #expect(abs(speeds[i] * 436.29 - SampleInstrument.frequency(of: 60 + i)) < 2)
        }
        _ = try page.evaluate("window.pianoTime = 0.1")
        try click(#"[data-testid="piano-version-0"]"#)
        try wait("\(state) === 'Recording' && window.keysPlayed.length === 4",
                 for: "changing versions without releasing the chord or stopping recording")
        _ = try page.evaluate("window.pianoTime = 0.2")
        try tapKey("Digit5", "5")
        try keyboardEvent("KeyA", "a", down: false)
        try keyboardEvent("KeyW", "w", down: false)
        try tapKey("KeyR", "r")
        try wait("\(state) === 'Take' && !\(notes)?.includes('C4')", for: "release in the new octave")
        try click(#"[data-testid="take-save"]"#)
        let take = folder.appendingPathComponent("Take.swift")
        let deadline = Date(timeIntervalSinceNow: 10)
        while !FileManager.default.fileExists(atPath: take.path) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        let source = try String(contentsOf: take, encoding: .utf8)
        #expect(source.hasPrefix("import ShakerMedia\n\nlet take: [InstrumentPerformance.Note] = ["))
        #expect(source.contains(".init(pitch: 60, start: 0.0, duration: "))
        #expect(source.contains(".init(pitch: 61, start: "))
        #expect(source.components(separatedBy: ".init(").count == 3)
        try tapKey("Space", " ")
        try wait("window.keysPlayed.length === 6", for: "scheduling both recorded notes")
        // Both recorded keys began together. Change versions 100 ms into the take.
        _ = try page.evaluate("window.pianoTime = window.noteStart + 0.1")
        try tapKey("ArrowDown")
        try wait("\(state) === 'Playing' && window.keysPlayed.length === 8",
                 for: "playing the compact patch without restarting the take")
        try wait(#"document.querySelector('[data-testid="piano-version-1"]')?.getAttribute('aria-valuetext') === 'Selected'"#,
                 for: "selecting the compact patch")
        let offsets = try #require(page.evaluate("window.offsets") as? [Double])
        try #require(offsets.count == 8)
        for i in [2, 3, 6, 7] { #expect(abs(offsets[i] - 0.1) < 0.0001) }
        try tapKey("Escape")
        _ = try page.evaluate("window.restorePianoClock(); true")
        // Resize with this take open. The phone has one octave of
        // touch targets. Check both fingers against the narrower layout.
        let keyWidth = #"document.querySelector('[data-testid="piano-key-KeyA"]')?.getBoundingClientRect().width"#
        try page.send("Emulation.setDeviceMetricsOverride", [
            "width": 390, "height": 844, "deviceScaleFactor": 1, "mobile": true,
        ])
        try wait("\(keyWidth) > 28 && \(keyWidth) < 52", for: "phone keyboard")
        try touchKeys()
        try page.send("Emulation.setDeviceMetricsOverride", [
            "width": 1280, "height": 800, "deviceScaleFactor": 1, "mobile": false,
        ])
        try wait("\(keyWidth) > 60", for: "desktop keyboard")
        try keyboardEvent("KeyF", "f", down: true)
        try wait("\(notes)?.includes('F5')", for: "a held key before focus loss")
        _ = try page.evaluate("window.dispatchEvent(new Event('blur'))")
        try wait("!\(notes)?.includes('F5')", for: "releasing held keys on blur")
        try keyboardEvent("KeyF", "f", down: false)
        try keyboardEvent("KeyA", "a", down: true)
        try wait("\(notes)?.includes('C5')", for: "holding a note before switching audio outputs")
        _ = try page.evaluate("window.pianoContext.dispatchEvent(new Event('sinkchange'))")
        try wait("!\(notes)?.includes('C5')", for: "silencing the old audio route")
        try keyboardEvent("KeyA", "a", down: false)
        try checkKeyboardFocus()
        try tapKey("ArrowDown")
        try wait(#"document.querySelector('[data-testid="piano-version-2"]')?.getAttribute('aria-valuetext') === 'Selected'"#,
                 for: "returning to the balanced patch")
        try click(#"[data-testid="audio-instrument"]"#)
        try wait(#"!!document.querySelector('[data-testid="audition-waveform"]')"#, for: "returning to the waveform")
    }

    func checkRecordingEnd() throws {
        let status = #"document.querySelector('[data-testid="take-state"]')?.innerText"#
        try click(#"[data-testid="take-record"]"#)
        try wait("\(status) === 'Ready'", for: "arming the instrument")
        try tapKey("KeyA", "a")
        try wait("\(status) === 'Recording'", for: "an open recording during a rest")
        // Move just the audio clock. No key, tap or other user input
        // should be needed to close a recording at its limit.
        _ = try page.evaluate(#"""
            (() => {
                const proto = BaseAudioContext.prototype;
                const clock = Object.getOwnPropertyDescriptor(proto, "currentTime");
                window.restoreClock = () => { Object.defineProperty(proto, "currentTime", clock); };
                Object.defineProperty(proto, "currentTime", {
                    ...clock, get() { return clock.get.call(this) + 61; }
                });
            })()
            """#)
        defer { _ = try? page.evaluate("window.restoreClock()") }
        let limit = #"document.querySelector('[data-testid="take-limit"]')?.innerText"#
        try wait("\(status) === 'Take' && \(limit)?.includes('60 seconds')",
                 for: "the keyboard finishing the recording and showing the time limit")
    }

    func checkKeyboardFocus() throws {
        // A focused editable field in the same panel keeps its shortcuts.
        // Leaving the field does not send keys back until the player is used.
        let allowed = try page.evaluate(#"""
            (() => {
                const count = window.keysPlayed.length;
                function press(target, overrides = {}) {
                    const event = new KeyboardEvent('keydown', {
                        key: 's', code: 'KeyS', bubbles: true, cancelable: true, ...overrides
                    });
                    return target.dispatchEvent(event);
                }
                for (const key of ['metaKey', 'altKey', 'ctrlKey', 'repeat']) {
                    if (!press(document.activeElement, { [key]: true })) return false;
                }
                const field = document.createElement('input');
                document.querySelector('[data-testid="piano-keys"]').appendChild(field);
                field.focus();
                const typed = document.activeElement === field && press(field);
                field.remove();
                return typed && press(document.activeElement) && count === window.keysPlayed.length;
            })()
            """#) as? Bool
        #expect(allowed == true)
        try click(#"[data-testid="piano-version-1"]"#)
    }

    func touchKeys() throws {
        try page.send("Emulation.setTouchEmulationEnabled", ["enabled": true, "maxTouchPoints": 3])
        defer { _ = try? page.send("Emulation.setTouchEmulationEnabled", ["enabled": false]) }
        let points = try #require(page.evaluate(#"""
            (() => {
                const node = code => document.querySelector('[data-testid="piano-key-' + code + '"]');
                node("KeyA").scrollIntoView({block: "center"});
                return ["KeyA", "KeyD", "KeyF"].map((code, index) => {
                    const box = node(code).getBoundingClientRect();
                    return {x:box.x + box.width / 2, y:box.y + box.height * 0.83, id:index ? 2 : 1};
                });
            })()
            """#) as? [Object])
        try #require(points.count == 3)
        let notes = #"document.querySelector('[data-testid="piano-notes"]')?.innerText"#
        try page.send("Input.dispatchTouchEvent", ["type": "touchStart", "touchPoints": [points[0], points[1]]])
        try wait("\(notes)?.includes('C5') && \(notes)?.includes('E5')", for: "a two-finger chord")
        try page.send("Input.dispatchTouchEvent", ["type": "touchMove", "touchPoints": [points[0], points[2]]])
        try wait("\(notes)?.includes('C5') && \(notes)?.includes('F5') && !\(notes)?.includes('E5')",
                 for: "sliding one finger without lifting the other")
        try page.send("Input.dispatchTouchEvent", ["type": "touchEnd", "touchPoints": [Object]()])
        try wait("!\(notes)?.includes('C5') && !\(notes)?.includes('F5')", for: "lifting both fingers")
        try page.send("Input.dispatchTouchEvent", ["type": "touchStart", "touchPoints": [points[1]]])
        try wait("\(notes)?.includes('E5')", for: "a touch about to be cancelled")
        try page.send("Input.dispatchTouchEvent", ["type": "touchCancel", "touchPoints": [Object]()])
        try wait("!\(notes)?.includes('E5')", for: "releasing the cancelled touch")
    }

    func checkWorkerMedia() throws {
        let image = ImageInput.gradient(width: 16, height: 16, first: 0, last: 0xFFFFFF)
        let settings = TraceSettings()
        let raster = try image.render([])
        let shape = try settings.trace(raster)
        let imageRecipe = ImageRecipe(source: image, effects: [.trace(settings), .invert])
        let sound = AudioRecipe(source: .tone(frequency: 441, duration: 0.1, wave: .sine),
                                effects: [.reconstruct(.compact)])
        let reference = AudioRecipe(source: .resource("Resources/refused.wav"), effects: sound.effects)
        let result = try #require(page.evaluate("""
            (async () => {
                const picker = (await import("./folder_picker.js")).createFolderPicker();
                async function run(job) {
                    return JSON.parse(await picker.processAudio("tool", JSON.stringify(job), !job.trace));
                }
                const traced = await run({trace:{bmp:\(try literal(raster.bmp())),settings:\(try literal(settings))}});
                const preview = await run({renderImage:{source:\(try literal(MediaDocument.image(imageRecipe).swiftSource()))}});
                const live = await run({render:{source:\(try literal(MediaDocument.audio(sound).swiftSource()))}});
                const refused = await run({render:{source:\(try literal(MediaDocument.audio(reference).swiftSource()))}});
                return {
                    shape:JSON.stringify(traced.traced._0), bmp:preview.image.bmp,
                    terminal:!!preview.image.drawing, wav:live.rendered.wav, refused:!!refused.failed
                };
            })()
            """) as? Object)
        let drawing = try #require(result["shape"] as? String)
        #expect(try JSONDecoder().decode(VectorImage.self, from: Data(drawing.utf8)) == shape)
        #expect(try result["bmp"] as? String == imageRecipe.render().bmp().base64EncodedString())
        #expect(result["terminal"] as? Bool == false && result["refused"] as? Bool == true)
        let audio = try #require(result["wav"] as? String)
        let output = try PCMBuffer(wav: #require(Data(base64Encoded: audio)))
        #expect(output.frameCount == 4_410 && output.channels == 1)
        let pitch = try #require(SampleInstrument.estimatePitch(in: output))
        #expect(abs(pitch - 441) < 1)
    }
}
