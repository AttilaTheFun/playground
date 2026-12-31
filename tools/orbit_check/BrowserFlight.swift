import Foundation

/// Browser observations only. All movement, taps, branch decisions and
/// time travel go through the real touch controls, never a game hook.
struct BrowserFlight {
    let page: Chrome

    private static let observe = #"""
        const check = window.orbitCheck = {frames:0, draws:0, starts:0, seconds:0, peak:0, errors:[]};
        const configure = GPUCanvasContext.prototype.configure;
        GPUCanvasContext.prototype.configure = function(options) {
            options.device.addEventListener("uncapturederror", e => check.errors.push(e.error.message));
            return configure.call(this, options);
        };
        for (const [type, method, counter] of [
            [GPUQueue, "submit", "frames"], [GPURenderPassEncoder, "draw", "draws"]
        ]) {
            const call = type.prototype[method];
            type.prototype[method] = function(...args) { check[counter]++; return call.apply(this, args); };
        }
        const start = AudioBufferSourceNode.prototype.start;
        AudioBufferSourceNode.prototype.start = function(...args) {
            const b = this.buffer;
            if (b && b.numberOfChannels === 2) {
                check.starts++;
                check.seconds += b.duration;
                const left = b.getChannelData(0), right = b.getChannelData(1);
                for (let i=0; i<left.length; i+=16) check.peak = Math.max(check.peak, Math.abs(left[i]), Math.abs(right[i]));
            }
            return start.apply(this, args);
        };
        """#

    func run(pilot: Bool, tour: Bool) throws {
        try page.open()
        try page.send("Page.addScriptToEvaluateOnNewDocument", ["source": Self.observe])
        try size(390, 844)
        try page.send("Page.navigate", ["url": Site.address])
        try wait("Begin flight", timeout: 45)
        guard try page.evaluate("!!window.orbitCheck") as? Bool == true else { throw Failure("No browser instrumentation") }
        if pilot {
            try journey()
            try checkFrameAndSound()
            try tap("Title screen")
            try tap("Flights")
        }
        try tap("Begin flight")
        try wait("Jump to Frost")
        try tap("Jump")
        try wait("IN FLIGHT")
        try wait("FROST")
        try wait("Walk to the beacon")
        let stick = try center("Move")
        try touch("touchStart", stick)
        try touch("touchMove", [stick[0], stick[1] - 54])
        try wait("Jump to Tide")
        try touch("touchEnd")
        try wait("♪ 2/6")
        try tap("Switch")
        try wait("Repel")
        print("Orbit touch reached Frost, lit the beacon and switched tools.")
        try branch()
        try checkFrameAndSound()
        if tour {
            try pause()
            try tap("Title screen")
            try wait("Continue")
            try size(844, 468)
            try tap("Flights")
            try tap("Watch flight")
            try wait("Take over")
            for text in ["FROST", "TIDE", "EMBER", "CHIME", "Jump to swing around Eclipse", "Glide home", "Dawn returns"] {
                try wait(text, timeout: 45)
            }
            try wait("Six voices brought the sun back.")
            print("Orbit's guided flight completed in landscape.")
            try checkFrameAndSound()
        }
    }

    /// Follow the same hints as a player. Each landing and interaction
    /// must show the expected body, prompt and number of restored voices.
    private func journey() throws {
        func see(_ place: String, _ voices: Int, _ prompts: String...) throws {
            let end = Date().addingTimeInterval(30)
            repeat {
                let hud = try text()
                guard !hud.contains("Take over") else { throw Failure("The touch pilot entered Watch flight") }
                if hud.contains(place), hud.contains("♪ \(voices)/6"), hud.contains("Jump"),
                   let hint = prompts.first(where: hud.contains) {
                    print("Orbit touch \(place) \(voices)/6 • \(hint)")
                    return
                }
                Thread.sleep(forTimeInterval: 0.04)
            } while Date() < end
            throw Failure("Expected \(place) \(voices)/6 \(prompts), saw \(try text().prefix(12))")
        }

        try tap("Begin flight")
        try see("MEADOW", 1, "Jump to Frost")
        try settle(0.8)
        try tap("Jump")
        try see("FROST", 1, "Walk to the beacon")
        try settle(0.8)
        try hold("Move") { try see("FROST", 2, "Jump to Tide") }

        try settle(1)
        try tap("Jump")
        try see("TIDE", 2, "Walk to the beacon")
        try settle(0.85)
        try hold("Move") { try see("TIDE", 2, "Hold Pull to catch the pearl") }
        try hold("Pull") { try see("TIDE", 3, "Jump to Ember") }

        try settle(1)
        try tap("Jump")
        try see("EMBER", 3, "Walk into the glowing arch")
        try settle(1.25)
        try hold("Move") { try see("EMBER", 3, "Tap Flip to walk the ceiling") }
        try settle(0.3)
        try tap("Flip")
        try see("EMBER", 3, "Walk the ceiling to the bell")
        try settle(0.75)
        try hold("Move") { try see("EMBER", 3, "Jump to drop back down") }
        try settle(0.7)
        try tap("Jump")
        try see("EMBER", 3, "Walk to the beacon")
        // After dropping from the ceiling the view turns almost 90°.
        try settle(2)
        try hold("Move") { try see("EMBER", 4, "Jump to Chime") }

        try settle(0.9)
        try tap("Jump")
        try see("CHIME", 4, "Walk to the beacon")
        try settle(0.85)
        try hold("Move") { try see("CHIME", 4, "Wait for the bubble", "Tap Ring now") }
        // The first visible pulse might be ending as we release the stick.
        // A missed press must wait for another pulse, just like the player.
        let ring = try center("Ring")
        for _ in 0..<3 {
            try see("CHIME", 4, "Tap Ring now")
            try tap(at: ring)
            try settle(0.2)
            if try text().contains("♪ 5/6") { break }
        }
        try see("CHIME", 5, "Jump to swing around Eclipse")
        try settle(0.9)
        try tap("Jump")
        try see("IN FLIGHT", 5, "Ride the curve")
        try see("IN FLIGHT", 6, "Glide home")
        try see("MEADOW", 6, "Carry the chord to the beacon")
        try settle(0.85)
        try hold("Move") { try see("MEADOW", 6, "The lost chord rings again", "The whole sky sings") }
        try wait("Dawn returns", timeout: 30)
        try wait("Six voices brought the sun back.")
        print("Orbit touch pilot reached dawn with all six voices.")
    }

    /// Orbit emits a stereo block every few simulation ticks. Count the
    /// duration of submitted audio so a slow renderer gets the same time
    /// to settle after landing as a fast one. No game clock or state hooks.
    private func settle(_ seconds: Double) throws {
        func elapsed() throws -> Double {
            guard let value = try page.evaluate("orbitCheck.seconds") as? Double else {
                throw Failure("Missing stereo clock")
            }
            return value
        }
        let target = try elapsed() + seconds
        let end = Date().addingTimeInterval(20)
        while try elapsed() < target {
            guard Date() < end else { throw Failure("Stereo clock stalled on \(try text().prefix(12))") }
            Thread.sleep(forTimeInterval: 0.04)
        }
    }

    private func hold(_ name: String, until reached: () throws -> Void) throws {
        let point = try center(name)
        try touch("touchStart", point)
        do {
            if name == "Move" { try touch("touchMove", [point[0], point[1] - 54]) }
            try reached()
        } catch {
            try? touch("touchEnd")
            throw error
        }
        try touch("touchEnd")
    }

    private func branch() throws {
        try pause()
        try tap("Theater")
        try wait("Last jump")
        let end = try timeline()
        guard end[0] == end[1], end[0] > 0 else { throw Failure("Theater did not open at the live frame") }
        try tap("Last jump")
        let launch = try timeline { $0[0] < end[0] }
        try tap("Play")
        try wait("Pause")
        _ = try timeline { $0[0] >= launch[0] + 0.4 }
        try tap("Pause")
        try wait("Play")
        let frozen = try timeline()
        guard launch[0] < frozen[0], frozen[0] < frozen[1], frozen[1] == end[1] else {
            throw Failure("Playback did not advance into the rewound jump")
        }
        let image = try picture()
        try touch("touchStart", [130, 320])
        try touch("touchMove", [195, 350])
        try touch("touchMove", [275, 410])
        // Finish the drag at rest. A fast flick can turn the following
        // tap into a request to stop kinetic scrolling in Chromium.
        Thread.sleep(forTimeInterval: 0.15)
        try touch("touchEnd")
        Thread.sleep(forTimeInterval: 0.35)
        guard try picture() != image, try timeline() == frozen else {
            throw Failure("The free camera must move without advancing the frozen take")
        }
        try tap("Play here")
        try wait("IN FLIGHT")
        // Resume clears the live clock. Make a real input change and see
        // it take effect before pausing, even on a slow software renderer.
        try wait("Attract")
        try tap("Switch")
        try wait("Repel")
        try tap("Switch")
        try wait("Anchor")
        try pause()
        try tap("Theater")
        try wait("Swap takes")
        let branch = try timeline()
        guard branch[1] < end[1] else { throw Failure("Expected a shorter take, got \(branch) for original \(end)") }
        try tap("Swap takes")
        _ = try timeline { $0[1] == end[1] }
        try tap("Swap takes")
        _ = try timeline { $0[1] == branch[1] }
        try tap("Back")
        try tap("Resume")
        try wait("Anchor")
        try wait("♪ 1/6")
        print("Orbit Theater rewound \(end[1])s, moved the frozen camera and exchanged the \(branch[1])s branch with the original.")
    }

    private func size(_ width: Int, _ height: Int) throws {
        try page.send("Emulation.setDeviceMetricsOverride", [
            "width": width, "height": height, "deviceScaleFactor": 1, "mobile": true,
        ])
        // CDP acknowledges the override before the old portrait surface
        // has necessarily been laid out again. Observe the actual canvas
        // before asking for the center of a button in the new orientation.
        if width > height {
            let ready = try page.evaluate("""
                (async () => {
                    let stable = 0;
                    for (let i=0; i<100; i++) {
                        await new Promise(requestAnimationFrame);
                        const ready = Array.from(document.querySelectorAll("canvas")).some(c => {
                            const r = c.getBoundingClientRect();
                            return r.width >= innerWidth * 0.9 && r.height >= innerHeight * 0.9 &&
                                r.width > r.height && c.width > c.height;
                        });
                        if (innerWidth == \(width) && innerHeight == \(height) && ready) {
                            if (++stable == 3) return true;
                        } else stable = 0;
                    }
                    return false;
                })()
                """)
            guard ready as? Bool == true else { throw Failure("The game did not resize to landscape") }
        }
    }

    private func text() throws -> [String] {
        let value = try page.evaluate("document.body?.innerText || ''") as? String ?? ""
        return value.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func wait(_ label: String, timeout: TimeInterval = 15) throws {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if try text().contains(label) { return }
            Thread.sleep(forTimeInterval: 0.08)
        } while Date() < deadline
        throw Failure("Expected '\(label)', saw \(try text().prefix(12))")
    }

    private func timeline(_ ready: ([Double]) -> Bool = { _ in true }) throws -> [Double] {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            let times: [Double] = try text().compactMap { $0.hasSuffix("s") ? Double($0.dropLast()) : nil }
            if times.count == 2 && ready(times) { return times }
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < deadline
        throw Failure("Unexpected Theater timeline \(try text().prefix(12))")
    }

    private func center(_ label: String) throws -> [Double] {
        let expression = """
            (async () => {
                let previous;
                for (let i=0; i<20; i++) {
                    await new Promise(requestAnimationFrame);
                    const el = Array.from(document.body.querySelectorAll('*')).find(
                        e => !e.childElementCount && e.innerText === '\(label)' && e.getBoundingClientRect().width);
                    if (!el) continue;
                    const r = el.getBoundingClientRect(), p = [r.x+r.width/2, r.y+r.height/2];
                    if (r.left < 0 || r.top < 0 || r.right > innerWidth || r.bottom > innerHeight) continue;
                    if (previous && Math.hypot(previous[0]-p[0], previous[1]-p[1]) < 1) return p;
                    previous = p;
                }
                return null;
            })()
            """
        guard let point = try page.evaluate(expression) as? [Double], point.count == 2 else {
            throw Failure("No hit target for \(label) on \(try text().prefix(12))")
        }
        return point
    }

    private func touch(_ kind: String, _ point: [Double] = []) throws {
        let points = point.isEmpty ? [] : [["x": point[0], "y": point[1], "id": 0]]
        try page.send("Input.dispatchTouchEvent", ["type": kind, "touchPoints": points])
    }

    private func tap(_ label: String) throws {
        try wait(label)
        try tap(at: center(label))
    }

    private func tap(at point: [Double]) throws {
        try touch("touchStart", point)
        Thread.sleep(forTimeInterval: 0.065)
        try touch("touchEnd")
    }

    private func pause() throws {
        // Center of the icon-only pause button at this portrait size.
        try tap(at: [347, 79])
        try wait("Flight paused")
    }

    private func picture() throws -> String {
        let shot = try page.send("Page.captureScreenshot", [
            "format": "png", "clip": ["x": 65, "y": 200, "width": 260, "height": 360, "scale": 0.5],
        ])
        guard let png = shot["data"] as? String, png.count > 1500 else { throw Failure("Empty Theater image") }
        return png
    }

    private func checkFrameAndSound() throws {
        let snapshot = try page.evaluate("""
            (async () => ({...orbitCheck, saved:!!localStorage.getItem("orbit-lost-chord-log-v1"),
                storage:[...Object.keys(localStorage), ...Object.keys(sessionStorage), ...await caches.keys()],
                databases:await indexedDB.databases()}))()
            """)
        func owned(_ key: String) -> Bool {
            key.hasPrefix("dev.shaker.orbit-") || key.hasPrefix("orbit-lost-chord-")
        }
        func database(_ entry: Object) -> Bool {
            guard let name = entry["name"] as? String else { return false }
            // The WASI filesystem opens a shared IndexedDB keyed by bundle
            // identifier. Its name is not a valid app storage or cache key.
            if name == "isomer-files" {
                return entry["version"] as? Int == 1 && page.loaded.contains("runtime/file_system.js")
            }
            return owned(name)
        }
        guard let report = snapshot as? Object,
              let errors = report["errors"] as? [String], errors.isEmpty,
              let frames = report["frames"] as? Int, frames > 10,
              let draws = report["draws"] as? Int, draws > frames,
              let starts = report["starts"] as? Int, starts > 3,
              let peak = report["peak"] as? Double, peak > 0, peak < 1,
              report["saved"] as? Bool == true,
              let storage = report["storage"] as? [String], storage.allSatisfy(owned),
              let databases = report["databases"] as? [Object], databases.allSatisfy(database),
              page.loaded.isSuperset(of: ["index.html", "runtime/boot.js", "app.wasm", "ViewportHost.js"]) else {
            throw Failure("Orbit rendering, audio, storage or load failure: \(String(describing: snapshot).prefix(500))")
        }
        print("Orbit checked \(frames) GPU submissions, \(starts) stereo buffers and \(page.loaded.count) local resources.")
    }
}
