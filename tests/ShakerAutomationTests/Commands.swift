import ShakerAutomation
import ShakerDocument
import ShakerGeometry
import ShakerOffline
import ShakerScene
import Testing

@Test func inspectAndChangeMass() throws {
    let doc = Template.countertop.document()
    let inspection = try Inspection(doc.scene, path: "vase", geometry: true)
    let vase = try #require(inspection.items.first)
    #expect(vase.systems == ["Physics.RigidBody", "Destruction.Brittle"])
    #expect(vase.localMesh?.closedAndOriented == true)
    let mass = try #require(vase.properties.first(where: { $0.id == "system.Physics.RigidBody.mass" }))
    #expect(mass.unit == "kg")
    var editor = try Editor(doc)
    try editor.apply([.set(path: vase.path, field: mass.id, value: 10)])
    let light = try Simulation(doc.scene, steps: 120, push: "vase")
    let heavy = try Simulation(editor.document.scene, steps: 120, push: "vase")
    #expect(light.scene.node(at: "vase") == nil)
    #expect(light.events.contains(where: { $0.body == "vase" && $0.surface == "floor" && $0.joules > 0.61 }))
    #expect(heavy.scene.node(at: "vase") != nil)
    #expect(doc.scene.node(at: "vase") != nil)
}

@Test func previewAngles() async throws {
    let doc = Template.countertop.document()
    let preview = try Preview(
        doc.scene, focus: "vase", options: RenderOptions(width: 60, height: 40, samples: 1, bounces: 0))
    let front = try await preview.render()
    let side = try await preview.render(angle: 1.5)
    #expect(front != side)
    let isolated = try Preview(
        doc.scene, focus: "vase", isolate: true,
        options: RenderOptions(width: 60, height: 40, samples: 1, bounces: 0))
    #expect(try await isolated.render() != front)
    #expect(throws: SceneError.self) { try Preview(doc.scene, isolate: true) }
    #expect(front.rgb.count == 7200)
    #expect(try await preview.render() == front)
}

@Test func builtInScenesRoundTrip() throws {
    for preset in Template.allCases {
        let doc = preset.document()
        #expect(try Document.read(doc.encoded()) == doc)
        #expect(throws: SceneError.self) { try Inspection(doc.scene, path: "no/such/path") }
    }
}
