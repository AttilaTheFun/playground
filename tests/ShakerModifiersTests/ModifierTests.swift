import Destruction
import Physics
import ShakerDocument
import ShakerMaterials
import ShakerModifiers
import ShakerScene
import Testing

@Test func chainAndHistory() throws {
    var editor = try Editor(Document(Scene("Studio") { Vase() }))
    try editor.select("vase")
    let plan = ModifierProgram([
        .init("ShakerScene", "steel"), .init("ShakerScene", "dirty"), .init("ShakerScene", "wet"),
        .init("Physics", "physical", ["mass": 0.65]), .init("Destruction", "destructible"),
    ])
    let expected = Vase().steel().dirty().wet().physical(mass: 0.65).destructible()
    #expect(try plan.apply(to: Vase().node) == expected)
    #expect(try plan.install(path: "vase", base: .clay, source: "a", revision: 0, in: &editor))
    #expect(editor.selected == expected)
    #expect(try !plan.install(path: "vase", base: .clay, source: "b", revision: 0, in: &editor))
    let again = ModifierProgram([.init("ShakerScene", "wet"), .init("Physics", "physical", ["mass": 2])])
    #expect(try again.install(path: "vase", base: .clay, source: "b", revision: 1, in: &editor))
    #expect(editor.selected == Vase().material(.clay).wet().physical(mass: 2))
    editor.undo()
    #expect(editor.selected == expected)
    #expect(editor.document.sources["Finish.swift"] == "a")
    editor.undo()
    #expect(editor.selected == Vase().node)
    #expect(editor.document.sources.isEmpty)
}

@Test func rejectUnknownAndOutOfRange() throws {
    let invalid: [ModifierProgram.Operation] = [
        .init("Physics", "physical"), .init("Physics", "physical", ["mass": -1]),
        .init("Destruction", "destructible", ["pieces": 7.1]),
        .init("Destruction", "destructible", ["pieces": 33]),
        .init("ShakerScene", "wet", ["amount": 2]), .init("Other", "steel"),
        .init("ShakerScene", "oak", ["x": 0]), .init("ShakerScene", "unknown"),
    ]
    var editor = try Editor(Document(Scene("Studio") { Vase() }))
    let previous = editor.document
    for op in invalid {
        let plan = ModifierProgram([.init("ShakerScene", "steel"), op])
        #expect(throws: SceneError.self) {
            try plan.install(path: "vase", base: .clay, source: "invalid", revision: 0, in: &editor)
        }
        #expect(editor.document == previous)
        #expect(!editor.canUndo)
    }
}

@Test func inputSnapshotAndUndo() throws {
    var editor = try Editor(Document(Scene("Controls") { Vase() }))
    try editor.select("vase")
    for n in 1...3 {
        let snapshot = FinishInputs(weight: Float(n), weathering: 0.2 * Float(n))
        let chain = ModifierProgram(
            [
                .init("ShakerScene", "steel"),
                .init("ShakerScene", "rusty", ["amount": snapshot.weathering]),
                .init("Physics", "physical", ["mass": snapshot.weight * 0.65]),
            ], version: 2)
        #expect(
            try chain.install(
                path: "vase", base: .clay, source: "program", revision: editor.revision, inputs: snapshot,
                group: n > 1 ? "slider" : nil, in: &editor))
        let selected = try #require(editor.selected)
        #expect(FinishInputs(node: selected) == snapshot)
        #expect(selected.component(RigidBody.type)?["mass"] == snapshot.weight * 0.65)
    }
    editor.undo()
    let node = try #require(editor.selected)
    #expect(FinishInputs(node: node)?.weight == 1)
    #expect(node.material.layers.first?.amount == 0.2)
    #expect(node.component(RigidBody.type)?["mass"] == 0.65)
    let invalid = ModifierProgram([], version: 2)
    let revision = editor.revision
    #expect(throws: SceneError.self) {
        try invalid.install(
            path: "vase", base: .clay, source: "bad", revision: revision, inputs: FinishInputs(weight: .nan),
            in: &editor)
    }
    #expect(revision == editor.revision)
}

@Test func optInHealth() throws {
    let health = ModifierProgram([.init("Destruction", "destructible", ["health": 120])])
    #expect(try health.apply(to: Vase().node) == Vase().destructible(health: 120))
    for arguments: [String: Float] in [["health": 100, "energy": 1], ["health": 0], ["health": -1]] {
        let invalid = ModifierProgram([.init("Destruction", "destructible", arguments)])
        #expect(throws: SceneError.self) { try invalid.apply(to: Vase().node) }
    }
}
