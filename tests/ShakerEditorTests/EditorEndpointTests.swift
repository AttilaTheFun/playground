import Foundation
import ShakerEditor
import Testing
#if canImport(SwiftUI)
import SwiftUI
#endif

@Editable private struct Particle {
    @Editable(value: 3) var count: Int
    @Editable(value: true) var visible: Bool
    @Editable(value: "initial") var label: String
}

private struct ParticleEditor: Editor {
    @Editing var particle: Particle
    #if canImport(SwiftUI)
    var body: some View { Text(particle.label) }
    #endif
}

private struct ContextEditor: Editor {
    @Editing var particle: Particle
    var context: EditorContext?

    init(editing: EditorBinding<Particle>, context: EditorContext) {
        self.init(editing: editing)
        self.context = context
    }

    #if canImport(SwiftUI)
    var body: some View { Text(particle.label) }
    #endif
}

@MainActor @Test func contextShowsOnlyTheGrantedNamesAndPreservesUnicodeSpelling() throws {
    let grant = Data(#"{"generation":"name","fields":{"label":"Café"}}"#.utf8)
    let guest = try EditorEndpoint(ContextEditor.self, snapshot: grant, initial: Particle())
    let editor = guest.editor
    let context = try #require(editor.context)
    #expect(context.allows("label"))
    #expect(!context.allows("visible"))
    editor.particle.visible = false
    #expect(guest.reply == nil)
    let typed = "Cafe\u{301}"
    editor.particle.label = typed
    let data = try #require(guest.reply)
    let result = try JSONDecoder().decode([String: String].self, from: data)
    #expect(result["value"]?.utf8.elementsEqual(typed.utf8) == true)
}

@MainActor @Test func guestMapsOnlyTheProjectedFieldsAndProposesASingleChange() throws {
    let grant = Data(#"{"generation":"g1","fields":{"count":"9","visible":"false"}}"#.utf8)
    let guest = try EditorEndpoint(ParticleEditor.self, snapshot: grant, initial: Particle())
    let editor = guest.editor
    #expect(editor.particle.count == 9)
    #expect(!editor.particle.visible)
    #expect(editor.particle.label == "initial")
    editor.particle.label = "forbidden"
    #expect(guest.reply == nil)
    editor.particle = Particle(count: 4, visible: true)
    #expect(guest.reply == nil)
    editor.particle.count = 10
    let data = try #require(guest.reply)
    #expect(try JSONDecoder().decode([String: String].self, from: data)
            == ["generation": "g1", "field": "count", "value": "10"])
    editor.particle.count = 11
    #expect(editor.particle.count == 10)
    #expect(guest.reply == data)
}

@MainActor @Test func mismatchedGuestSchemaRejectsInitialization() {
    for fields in [#"{"color":"blue"}"#, #"{"count":"wrong"}"#, "{}"] {
        let data = Data("{\"generation\":\"g2\",\"fields\":\(fields)}".utf8)
        #expect(throws: EditorEndpoint<ParticleEditor>.Failure.self) {
            try EditorEndpoint(ParticleEditor.self, snapshot: data, initial: Particle())
        }
    }
}
