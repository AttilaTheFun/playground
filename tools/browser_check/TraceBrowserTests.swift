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
        }
    }
}
