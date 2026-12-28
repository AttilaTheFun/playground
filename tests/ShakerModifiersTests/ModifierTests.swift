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
