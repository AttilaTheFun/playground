import ShakerEditor
import Testing
#if canImport(SwiftUI)
import SwiftUI
#endif

@Editable
private struct Planet: Equatable, Sendable {
    @Editable(value: 9.81, range: 0...100) var gravity: Float
}

private struct PlanetEditor: Editor {
    @Editing var planet: Planet

    #if canImport(SwiftUI)
    var body: some View {
        Slider(value: $planet.gravity, in: 0...100)
    }
    #endif
}

// Same file, same module, no handwritten initializer. Each site has a distinct declaration.
#Editor("Earth") { Planet() }
#Editor { Planet() }
#Editor(using: PlanetEditor.self) { Planet(gravity: 4) }
#Editor("Heavy", using: PlanetEditor.self) { Planet(gravity: 12) }

@Editable
private struct Orbit: Equatable {
    @Editable("Planet name") var title: String = "Earth"
    @Editable("Rings", range: 1...10) var rings: Int = 2
    @Editable(range: 0...100) var gravity: Float = 9.81
    @Editable("Rings") var ringsVisible: Bool = true
}

private struct OrbitEditor: Editor {
    @Editing var orbit: Orbit

    #if canImport(SwiftUI)
    var body: some View { TextField("Name", text: $orbit.title) }
    #endif
}

// The compiler resolves both factories before it can see an extension initializer.
#Editor { Orbit(rings: 4) }
#Editor("Orbit", using: OrbitEditor.self) { Orbit(title: "Saturn", gravity: 10) }

@Editable
private struct MixedDefaults {
    @Editable(value: true) var visible: Bool
    @Editable(range: nil) var title: String = "Moon"
}

#Editor { MixedDefaults(visible: false) }

@Test @MainActor func sameModulePartialOverridesPreserveStoredDefaultsAndFieldIdentity() throws {
    var orbit = Orbit(rings: 4)
    let editor = OrbitEditor(editing: .init(get: { orbit }, set: { orbit = $0 }))
    #expect(orbit.title == "Earth" && orbit.gravity == 9.81)
    #expect(Orbit.editableFields.map(\.name) == ["title", "rings", "gravity", "ringsVisible"])
    #expect(Orbit.editableFields.map(\.label) == ["Planet name", "Rings", nil, "Rings"])
    let field = try #require(Orbit.editableFields[1] as? EditableProperty<Orbit, Int>)
    #expect(field.defaultValue == 2 && field.range == 1...10)
    #expect(orbit[keyPath: field.keyPath] == 4)
    editor.$orbit.ringsVisible.wrappedValue = false
    #expect(!orbit.ringsVisible && orbit.rings == 4)
    #expect(MixedDefaults(visible: false).title == "Moon")
    #expect(MixedDefaults(title: "Mars").visible)
}

@Editable
private struct Moon {
    @Editable(value: "Moon") var name: String
    @Editable(value: 1.62, range: 0...20) var gravity: Double
    @Editable(value: true) var visible: Bool
    var orbit = 7
}

@Test func defaultsAndTypedOverrides() {
    #expect(Planet().gravity == 9.81)
    #expect(Planet(gravity: 12).gravity == 12)
    let moon = Moon(gravity: 2.4)
    #expect(moon.gravity == 2.4)
    #expect(moon.visible)
    #expect(moon.name == "Moon")
    #expect(moon.orbit == 7)
}

@Test func orderedMetadataExcludesOrdinaryState() throws {
    #expect(Moon.editableFields.map(\.name) == ["name", "gravity", "visible"])
    let field = try #require(Planet.editableFields.first as? EditableProperty<Planet, Float>)
    #expect(field.keyPath == \Planet.gravity)
    #expect(field.range == 0...100)
    #expect(field.defaultValue == 9.81)
    var planet = Planet()
    planet[keyPath: field.keyPath] = 15
    #expect(planet.gravity == 15)
}

@MainActor
@Test func customEditorReadsAndWritesTheSource() {
    var source = Planet()
    var writes = [Planet]()
    let editor = PlanetEditor(editing: .init(get: { source }, set: {
        source = $0
        writes.append($0)
    }))
    editor.$planet.gravity.wrappedValue = 14
    #expect(source.gravity == 14)
    editor.planet.gravity = 11
    #expect(source.gravity == 11)
    source.gravity = 17
    #expect(editor.planet.gravity == 17)
    #expect(writes.map(\.gravity) == [14, 11])
}

@MainActor
@Test func declarationsAreLazyAndKeepTheChosenEditor() {
    var count = 0
    let site = EditorDeclaration("Heavy", using: PlanetEditor.self) {
        count += 1
        return Planet(gravity: 12)
    }
    #expect(count == 0)
    #expect(site.name == "Heavy")
    #expect(site.editor == PlanetEditor.self)
    #expect(site.makeModel().gravity == 12)
    #expect(count == 1)
}
