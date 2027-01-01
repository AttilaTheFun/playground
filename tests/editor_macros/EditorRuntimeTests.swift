import ShakerEditor
import SwiftUI
import Testing

private struct Planet {
    var gravity: Float = 9.81
}

private struct GravityEditor: Editor {
    let source: Binding<Planet>

    init(editing: EditorBinding<Planet>) { source = editing }

    var body: some View {
        Slider(value: source.gravity, in: 0...100)
    }
}

@MainActor
@Test func hostCreatesACustomSwiftUIEditorOverItsSource() throws {
    let site = EditorDeclaration(using: GravityEditor.self) { Planet() }
    #expect(site.name == "Planet")
    let editorType = try #require(site.editor)
    var model = site.makeModel()
    let binding = Binding(get: { model }, set: { model = $0 })
    let editor = try #require(editorType.init(editing: binding) as? GravityEditor)
    _ = editor.body
    editor.source.gravity.wrappedValue = 12
    #expect(model.gravity == 12)
    model.gravity = 6
    #expect(editor.source.gravity.wrappedValue == 6)
}
