import Models
import ShakerEditor
import ShakerScene
import Testing
#if canImport(SwiftUI)
import SwiftUI
#endif

private struct PlanetEditor: Editor {
    @Editing var planet: Planet

    #if canImport(SwiftUI)
    var body: some View {
        Slider(value: $planet.gravity, in: 0...100)
    }
    #endif
}

#Editor("Earth") { Planet() }
#Editor("Heavy", using: PlanetEditor.self) { Planet(gravity: 12) }

@Test @MainActor func publicModelAndCustomEditor() {
    var model = Planet()
    #expect(model.gravity == 9.81)
    #expect(Planet.editableFields.map(\.name) == ["gravity", "enabled"])
    let editor = PlanetEditor(editing: .init(get: { model }, set: { model = $0 }))
    editor.$planet.gravity.wrappedValue = 12
    #expect(model == Planet(gravity: 12))
    editor.planet.enabled = false
    #expect(model == Planet(gravity: 12, enabled: false))
}

@Test func sceneInputsAndModelMacrosCoexist() {
    @SceneInput("height", "Height", 0.1...1) var height: Float = 0.4
    #expect(height == 0.4)
    #expect($height.value == 0.4)
    #expect(Planet(enabled: false).gravity == 9.81)
}
