import ShakerAnimation
import ShakerAutomation
import ShakerDocument
import ShakerGeometry
import ShakerOffline
import ShakerRendering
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

@Test func furnishedInteriorIsEditableAndClosed() throws {
    var editor = try Editor(Template.livingRoom.document())
    let report = try Inspection(editor.document.scene, geometry: true)
    #expect(report.visibleMeshes > 600)
    #expect(report.items.allSatisfy { $0.localMesh?.closedAndOriented != false })
    let path = "seating/chair"
    try editor.select(path)
    let old = editor.document
    try editor.apply([.set(path: path, field: "position.x", value: -1.9)])
    #expect(editor.selected?.transform.position.x == -1.9)
    #expect(editor.selected?.children.isEmpty == false)
    editor.undo()
    #expect(editor.document == old)
}

@Test func chunkedMovie() async throws {
    let start = Camera(eye: [0, 0, 1], target: .zero)
    let end = Camera(eye: [1, 0, 0], target: .zero)
    let move = CameraTrack([CameraKey(0, start), CameraKey(2, end)])
    let clip = Clip("Overture", duration: 2, tracks: [], camera: move)
    let doc = Document(Scene("Sketch") { Vase() }, animation: clip)
    let preview = RenderOptions(width: 36, height: 24, samples: 1, bounces: 0)
    let job = try FrameSequence(doc, fps: 24, first: 23, count: 3, options: preview)
    #expect(job.frames == 23..<26)
    #expect(try FrameSequence(doc, fps: 24).frames == 0..<48)
    var cache = MeshCache()
    let frame = try job.frame(24, cache: &cache)
    #expect(frame.camera == (try move.sample(at: 1)))
    #expect(throws: SceneError.self) { try job.frame(26, cache: &cache) }
    #expect(throws: SceneError.self) { try FrameSequence(doc, fps: 24, first: 48) }
    #expect(throws: SceneError.self) { try FrameSequence(doc, fps: 24, count: Int.max) }
    #expect(throws: SceneError.self) { try FrameSequence(doc, fps: .nan) }
    #expect(throws: SceneError.self) { try FrameSequence(Template.blank.document()) }
    let expected = try await Renderer(frame, options: preview).render()
    try await job.render { index, image in
        if index == 24 { #expect(image == expected) }
        #expect(image.rgb.count == 36 * 24 * 3)
    }
}

@Test func progressiveStrikes() throws {
    let doc = Template.impacts.document()
    let first = try Simulation(doc.scene, steps: 30)
    let second = try Simulation(doc.scene, steps: 54)
    let a = try #require(first.scene.node(at: "vase"))
    let b = try #require(second.scene.node(at: "vase"))
    let damage = try #require(a.component("Destruction.Brittle")?["damage"])
    #expect(damage > 20 && damage < 24)
    #expect((b.component("Destruction.Brittle")?["damage"] ?? 0) > 44)
    #expect(!a.children.isEmpty && b.children.count > a.children.count)
    let third = try Simulation(doc.scene, steps: 80)
    #expect(third.scene.node(at: "vase") == nil)
    var editor = try Editor(doc)
    try editor.apply([.set(path: "vase", field: "system.Destruction.Brittle.health", value: 100)])
    let stronger = try Simulation(editor.document.scene, steps: 80)
    #expect(stronger.scene.node(at: "vase") != nil)
    #expect(doc.scene.node(at: "vase")?.children.isEmpty == true)
}

@Test func recordedShotsSurviveRoundTripAndHitTheVessel() throws {
    var doc = Template.countertop.document()
    let target = Vector3(0.32, 1.1, 0.12)
    let shot = try Shot.ball(in: doc.scene, from: doc.scene.camera, at: target, tick: 40)
    try Edit.add(parent: nil, node: shot).apply(to: &doc)
    let next = try Shot.ball(in: doc.scene, from: doc.scene.camera, at: target)
    #expect(shot.id != next.id)
    let restored = try Document.read(doc.encoded())
    let early = try Simulation(restored.scene, steps: 39)
    #expect(early.scene.node(at: shot.id) == nil)
    let result = try Simulation(restored.scene, steps: 80)
    let hit = try #require(result.events.first { $0.body == "vase" && $0.surface == shot.id })
    #expect(hit.tick > 40)
    #expect(hit.joules > 0.61)
    #expect(result.scene.node(at: "vase") == nil)
    let repeatRun = try Simulation(doc.scene, steps: 80)
    #expect(result.scene == repeatRun.scene)
}

@Test func catalogRegistrationAndInstanceEditing() throws {
    let library = try Catalog.builtins
    let assets = try Catalog.describe(library)
    #expect(assets.count == 12)
    #expect(assets.allSatisfy { $0.meshes > 0 && $0.triangles > 0 })
    let chair = try library.asset("Furniture.Chair")
    #expect(throws: SceneError.self) { try ModelLibrary([chair, chair]) }
    var editor = try Editor(Template.atelier.document())
    let first = try Catalog.place(chair, in: editor.document.scene, at: [1, 2, 3], yaw: 0.6)
    try editor.apply([.add(parent: nil, node: first)])
    try editor.select(first.id)
    let repeatChair = try Catalog.place(chair, in: editor.document.scene, at: [3, 0, 0])
    #expect(repeatChair.id == "chair-2")
    #expect(throws: SceneError.duplicateID("chair")) {
        try Catalog.place(chair, in: editor.document.scene, at: .zero, id: "chair")
    }
    let old = try #require(editor.document.scene.node(at: "chair/seat"))
    try editor.apply([.set(path: "chair/seat", field: "material.roughness", value: 0.11)])
    let adjusted = try #require(editor.selected)
    try editor.apply([Catalog.restyle(adjusted, path: first.id, style: "flax", in: library)])
    #expect(editor.selected?.asset?.style == "flax")
    #expect(editor.selected?.transform == first.transform)
    #expect(editor.document.scene.node(at: "chair/seat")?.material.name == old.material.name)
    #expect(editor.document.scene.node(at: "chair/seat")?.material.base.roughness == 0.11)
    #expect(editor.document.scene.node(at: "chair/left/foreleg")?.material.name == "Oak")
    let placed = try Document.read(editor.document.encoded())
    #expect(placed == editor.document)
    let state = try Inspection(placed.scene)
    let y = state.items.filter { $0.path.hasPrefix("chair/") }.compactMap { $0.worldBounds?.minimum.y }.min()
    #expect(try abs(#require(y) - 2) < 1e-5)
    editor.undo()
    #expect(editor.selected == adjusted)
    editor.redo()
    #expect(editor.document == placed)
}
