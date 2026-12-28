import ShakerDocument
import ShakerLive
import ShakerScene
import Testing

private func makeEditor() throws -> Editor {
    var editor = try Editor(Document(Scene("Study") { Vase(height: 4, base: 2, neck: 1, bulge: 0.5) }))
    try editor.select("vase")
    return editor
}

private func revised(_ t: Float, _ base: Float, _ neck: Float, _ bulge: Float) -> Float {
    base + (neck - base) * t + bulge * 8 * t * (1 - t)
}

@Test func lastWorkingGeneration() throws {
    var editor = try makeEditor()
    var live = LiveVase(path: "vase")
    let a = try live.request(editor)
    let first = a.evaluate(Vase.radiusV1)
    #expect([first[0], first[16], first[32]] == [2, 2, 1])
    try live.publish(a, samples: first, in: editor)
    let b = try live.request(editor, source: "revision 2")
    let second = b.evaluate(revised)
    #expect([second[0], second[16], second[32]] == [2, 2.5, 1])
    try live.publish(b, samples: second, in: editor)
    #expect(live.active?.mesh.bounds.maximum.x == 2.5625)
    let broken = try live.request(editor, source: "broken")
    live.reject(broken, in: editor, diagnostic: "Expected expression")
    try editor.apply([.set(path: "vase", field: "geometry.bulge", value: 1)])
    let slider = try live.request(editor)
    #expect(slider.source == b.source)
    let samples = slider.evaluate(revised)
    #expect(samples[16] == 3.5)
    try live.publish(slider, samples: samples, in: editor)
    #expect(live.active?.generation == 2)
    #expect(live.diagnostic == "Expected expression")
    let display = try #require(try live.active?.preview(in: editor.document.scene))
    #expect(display.roots[0].id == editor.selection)
    #expect(display.roots[0].geometry != editor.selected?.geometry)
    editor.undo()
    let undo = try live.request(editor)
    #expect(undo.evaluate(revised) == second)
    #expect(editor.canRedo)
    #expect(editor.selection == "vase")
}

@Test func staleAndInvalidSamples() throws {
    var live = LiveVase(path: "vase")
    var editor = try makeEditor()
    let old = try live.request(editor)
    let candidate = try live.request(editor, source: "new")
    #expect(try !live.publish(old, samples: old.evaluate(Vase.radiusV1), in: editor))
    try live.publish(candidate, samples: candidate.evaluate(revised), in: editor)
    for samples: [Float] in [
        [], [1], Array(repeating: Float.nan, count: 33), Array(repeating: 0, count: 33),
        Array(repeating: 33, count: 33),
    ] {
        let request = try live.request(editor, source: "rejected")
        #expect(throws: SceneError.self) { try live.publish(request, samples: samples, in: editor) }
        #expect(live.active?.generation == 1)
        #expect(live.active?.request == candidate)
    }
    let pending = try live.request(editor)
    try editor.apply([.rename(path: "vase", name: "Porcelain")])
    editor.undo()
    let values = pending.evaluate(revised)
    #expect(try !live.publish(pending, samples: values, in: editor))
}
