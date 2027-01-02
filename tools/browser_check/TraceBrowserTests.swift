import Foundation
import ShakerMedia
import Testing

extension EditorBrowserTests {
    @Test func liveTraceEditsAnImportedImage() throws {
        try withBrowserEditor { editor, work in
            let image = OfficeBrowser(editor: editor, work: work, owner: "image", entry: "Daybreak")
            try image.create("Creative Album", named: "Badge", ready: "live-trace")
            // A single rectangle on transparent paper. The PNG decoder
            // must composite on white or the trace will fill the canvas.
            let data = try #require(try editor.page.evaluate("""
                (() => {
                    const c = document.createElement("canvas");
                    c.width = 32; c.height = 16;
                    c.getContext("2d").fillRect(4, 2, 24, 12);
                    return c.toDataURL().split(",")[1];
                })()
                """) as? String)
            let file = work.appendingPathComponent("Badge.png")
            try #require(Data(base64Encoded: data)).write(to: file)
            try image.observeSaves()
            try image.selectFile(file) { try editor.click("button,span", text: "Import Image…") }
            // Import updates both the path inventory and the Swift source.
            let imported = try image.saved(2)
            try editor.wait("document.body.innerText.includes('32 × 16 px')", for: "PNG preview")
            try image.hit("live-trace")
            try editor.wait("document.body.innerText.includes(' commands')", for: "Live Trace preview")
            try editor.click("button,span", text: "Apply")
            let live = try image.saved(3)
            #expect(imported.contains("Import-") && !imported.contains(".trace("))
            #expect(live.contains("Import-") && live.contains(".trace(TraceSettings("))
            let svg = String(decoding: try image.download("Drawing.svg"), as: UTF8.self)
            #expect(svg.contains("viewBox=\"0 0 32 16\""))
            try editor.click("button,span", text: "Flatten…")
            try editor.click("button,span", text: "Flatten")
            let flat = try image.saved(4)
            guard case .image(let recipe) = try MediaDocument(swiftSource: flat),
                  case .vector(let drawing) = recipe.source else {
                Issue.record("Expected an editable vector after Flatten")
                return
            }
            #expect(drawing.paths.count == 1 && recipe.resourcePaths.isEmpty && recipe.effects.isEmpty)
            let pixels = try recipe.render().pixels
            #expect(pixels.count == 32 * 16 * 3 && pixels.filter { $0 == 0 }.count == 24 * 12 * 3)
            try image.undo()
            #expect(try image.saved(5) == live)
            try image.redo()
            #expect(try image.saved(6) == flat)

            // Cancel at the top left, then drag the opposite corner. Only
            // that second touch may move a handle or create an Undo step.
            try image.hit("edit-paths")
            let page = editor.page
            let canvas = "[...document.images].find(i => i.naturalWidth === 32 && i.naturalHeight === 16)"
            try editor.wait(canvas, for: "editable drawing")
            let points = try #require(try page.evaluate("""
                (() => {
                    const image = \(canvas);
                    image.scrollIntoView({block: "center"});
                    const r = image.getBoundingClientRect();
                    return [[4,2], [6,4], [28,14], [26,12]].map(([x,y]) =>
                        ({x: r.x + x * r.width / 32, y: r.y + y * r.height / 16, id: 1}));
                })()
                """) as? [Object])
            try #require(points.count == 4)
            try page.send("Emulation.setTouchEmulationEnabled", ["enabled": true])
            for (i, end) in [(0, "touchCancel"), (2, "touchEnd")] {
                try page.send("Input.dispatchTouchEvent", ["type": "touchStart", "touchPoints": [points[i]]])
                try page.send("Input.dispatchTouchEvent", ["type": "touchMove", "touchPoints": [points[i + 1]]])
                try page.send("Input.dispatchTouchEvent", ["type": end, "touchPoints": [Object]()])
            }
            try page.send("Emulation.setTouchEmulationEnabled", ["enabled": false])
            let handle = try #require(drawing.nearestHandle(to: [28, 14]))
            let expected = try drawing.moving(handle, to: [26, 12])
            let moved = try MediaDocument(swiftSource: image.saved(7))
            #expect(moved == .image(ImageRecipe(source: .vector(expected))))
            try image.undo()
            #expect(try image.saved(8) == flat)
            try editor.checkReviewedToolBytes()
            try editor.checkBinaryToolWorker()
        }
    }
}

private extension Editor {
    // Reuse the open editor and its IndexedDB. Compare text, resources and
    // canonical module spelling, including browsers without toBase64().
    func checkReviewedToolBytes() throws {
        let checks = try #require(page.evaluate(#"""
            (async () => {
                const picker = (await import("./folder_picker.js")).createFolderPicker();
                const id = "folder-reviewed-tool", encoded = "AGFzbQEAAAA=";
                const module = new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0]);
                const verify = (text = "Café", asset = "AP8=") =>
                    picker.verifyTool(id, 2, JSON.stringify({0: text, 1: asset}), module);
                await picker.createSources(id, JSON.stringify(["Café", "AP8=", encoded]));
                const checks = [];
                try {
                    for (const fallback of [false, true]) {
                        if (fallback) Object.defineProperty(module, "toBase64", {value: undefined});
                        checks.push(await verify(), await verify("Cafe\u0301"), await verify("Café", "AAI="));
                        // Changed byte, nonzero padding bits, invalid symbol and missing padding.
                        for (const changed of ["AGFzbQEAAAE=", "AGFzbQEAAAB=", "AGFzbQEAAA*=", "AGFzbQEAAAA"]) {
                            if (!await picker.replaceSource(id, 2, encoded, changed)) throw Error("Module missing");
                            checks.push(await verify());
                            if (!await picker.replaceSource(id, 2, changed, encoded)) throw Error("Module changed");
                        }
                        checks.push(await verify());
                    }
                } finally { await picker.removeSources(id); }
                return checks;
            })()
            """#) as? [Bool])
        let expected = [true, false, false, false, false, false, false, true]
        #expect(checks == expected + expected)
    }

    func checkBinaryToolWorker() throws {
        let result = try #require(page.evaluate("""
            (async () => {
                const guest = (await import("./guest_editor.js")).createGuestEditor();
                // An import-free Wasm tool echoes the input by returning its
                // length. Both byte views share memory with unrelated data.
                const list = bytes => [bytes.length, ...bytes];
                const name = text => list(new TextEncoder().encode(text));
                const module = new Uint8Array([
                    42, 0, 97, 115, 109, 1, 0, 0, 0,
                    1, ...list([3, 96, 0, 0, 96, 1, 127, 1, 127, 96, 3, 127, 127, 127, 1, 127]),
                    3, ...list([3, 0, 1, 2]),
                    5, ...list([1, 1, 66, 66]),
                    7, ...list([4, ...name("memory"), 2, 0, ...name("_initialize"), 0, 0,
                        ...name("shaker_tool_alloc"), 0, 1, ...name("shaker_tool_call"), 0, 2]),
                    10, ...list([3, 2, 0, 11, 4, 0, 65, 1, 11, 4, 0, 32, 1, 11]), 42
                ]).subarray(1, -1);
                const input = new Uint8Array([42, 0, 1, 2, 255, 42]).subarray(1, -1);
                const post = Worker.prototype.postMessage;
                let isolated = false;
                Worker.prototype.postMessage = function(message) {
                    if (message.phase === "tool") {
                        isolated = message.module instanceof Uint8Array && message.input instanceof Uint8Array &&
                            message.module.buffer.byteLength === module.length &&
                            message.input.buffer.byteLength === input.length;
                    }
                    return post.apply(this, arguments);
                };
                try {
                    const reply = await guest.tool("views", module, input, 3000);
                    const rejected = await guest.tool("bad", "AGFzbQEAAAA=", input, 3000);
                    return {isolated, reply, rejected};
                } finally { Worker.prototype.postMessage = post; }
            })()
            """) as? Object)
        #expect(result["isolated"] as? Bool == true)
        #expect(result["reply"] as? String == "AAEC/w==")
        #expect(result["rejected"] as? String == "")
    }
}
