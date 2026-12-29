import Foundation
import Physics
import ShakerAnimation
import ShakerDocument
import ShakerGeometry
import ShakerScene
import Testing

private func study() -> Document {
    Document(
        Scene("Study") {
            Node("display") { Vase().oak().varnished().physical(mass: 0.7) }
        }, sources: ["Shape.swift": "// Profile"])
}

@Test func serializeAndEdit() throws {
    let base = study()
    let file = try base.encoded()
    let decoded = try Document.read(file)
    #expect(decoded == base)
    #expect(try decoded.encoded() == file)
    var editor = try Editor(decoded)
    let path = "display/vase"
    try editor.select(path)
    let commands: [Edit] = [
        .set(path: path, field: "geometry.bulge", value: 0.1),
        .set(path: path, field: "system.Physics.RigidBody.mass", value: 1.2),
        .set(path: path, field: "material.layer.0", value: 0.4),
        .set(path: path, field: "position.z", value: 3.4),
    ]
    let batch = try JSONDecoder().decode([Edit].self, from: JSONEncoder().encode(commands))
    try editor.apply(batch)
    let node = try #require(editor.selected)
    #expect(node.transform.position.z == 3.4)
    #expect(node.component(RigidBody.type)?["mass"] == 1.2)
    #expect(node.material.layers.first?.amount == 0.4)
    #expect(node.properties.first { $0.id == "geometry.bulge" }?.value == 0.1)
    #expect(editor.revision == 1)
    editor.undo()
    #expect(editor.document == base)
    editor.redo()
    #expect(editor.selected == node)
    #expect(editor.revision == 3)
}

@Test func gestureHistory() throws {
    var editor = try Editor(study())
    let path = "display/vase"
    try editor.select(path)
    for i in 0..<100 {
        try editor.apply([.set(path: path, field: "position.x", value: Float(i))], group: "drag")
    }
    editor.endGesture()
    try editor.apply([.remove(path: "display")])
    #expect(editor.selected == nil)
    editor.undo()
    #expect(editor.selection == path)
    #expect(editor.selected?.transform.position.x == 99)
    editor.undo()
    #expect(!editor.canUndo)
    #expect(editor.selected?.transform.position.x == 0)
    try editor.apply([.set(path: path, field: "geometry.neck", value: 0.032)])
    #expect(!editor.canRedo)
}

@Test func atomicFailure() throws {
    var editor = try Editor(study())
    for edit in [
        Edit.add(parent: nil, node: Node("display")),
        .add(parent: "display", node: Node("bad", geometry: .sphere(radius: -1))),
        .set(path: "display/vase", field: "geometry.segments", value: 13.5),
        .source(file: "../parent.swift", swift: ""),
        .set(path: "display/vase", field: "scale.x", value: 0),
    ] {
        #expect(throws: (any Error).self) {
            try editor.apply([.rename(path: "display", name: "Lost"), edit])
        }
    }
    #expect(editor.revision == 0)
    #expect(!editor.canUndo)
    #expect(editor.document == study())
    var data = try study().encoded()
    data = Data(
        String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"version\" : 1", with: "\"version\" : 9")
            .utf8)
    #expect(throws: SceneError.invalidDocument) { try Document.read(data) }
}

@Test func clipSeekAndLoop() throws {
    var base = study()
    let track = Track("display", .rotation(axis: [0, 0, 1]), [.init(0, 0), .init(2, 4 * .pi)])
    let swelling = Track(
        "display/vase", .property("geometry.bulge"), [.init(0, 0), .init(2, 1)], interpolation: .smooth)
    base.animation = Clip("Spin", duration: 2, tracks: [track, swelling])
    let doc = try Document.read(base.encoded())
    let quarter = try doc.pose(at: 0.5)
    let group = try #require(quarter.node(at: "display"))
    #expect((group.transform.direction([1, 0, 0]) - Vector3(-1, 0, 0)).length < 1e-5)
    #expect(try swelling.sample(at: 0.5) == 0.15625)
    #expect(try doc.pose(at: 2.5, looping: true) == quarter)
    #expect(try doc.pose(at: -1.5, looping: true) == quarter)
    #expect(try doc.pose(at: 0.5) == quarter)
    #expect(try doc.pose(at: 3) == doc.pose(at: 2))
    var editor = try Editor(doc)
    #expect(throws: SceneError.self) { try editor.apply([.remove(path: "display/vase")]) }
    try editor.apply([.animate(nil), .remove(path: "display/vase")])
    #expect(editor.document.animation == nil)
    editor.undo()
    #expect(editor.document == doc)
}

@Test func discreteTrackValidation() throws {
    var discrete = Track("display/vase", .property("geometry.segments"), [.init(0, 8), .init(1, 64)])
    let scene = study().scene
    #expect(throws: SceneError.self) { try Clip("Step", duration: 1, tracks: [discrete]).validate(for: scene) }
    discrete.interpolation = .hold
    try Clip("Step", duration: 1, tracks: [discrete]).validate(for: scene)
    #expect(try discrete.sample(at: 0.999) == 8)
    #expect(try discrete.sample(at: 1) == 64)
    #expect(throws: SceneError.self) {
        try Clip("Duplicate", duration: 1, tracks: [discrete, discrete]).validate(for: scene)
    }
    discrete.keys.append(.init(1, 24))
    #expect(throws: SceneError.self) {
        try Clip("Out of order", duration: 1, tracks: [discrete]).validate(for: scene)
    }
}

@Test func versionsAreIndependent() throws {
    let fm = FileManager.default
    let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: directory) }
    let store = Archive(directory: directory)
    #expect(try store.versions().isEmpty)
    var doc = study()
    let a = try store.save(doc)
    doc.scene.name = "../My / new room"
    doc.drafts = ["Radius.swift": "func broken("]
    let b = try store.save(doc)
    try Data([1, 2]).write(to: directory.appendingPathComponent(".unfinished.pending"))
    var invalid = doc
    invalid.drafts = ["../escape": "bad"]
    #expect(throws: SceneError.invalidDocument) { try store.save(invalid) }
    #expect(a != b)
    #expect(try store.versions().count == 2)
    #expect(try store.open(a) == study())
    #expect(try store.open(b) == doc)
    #expect(throws: SceneError.invalidDocument) { try store.open("../" + a) }
}

@Test func orbitAroundTargetAndFocus() throws {
    let start = Camera(eye: [0, 0, 3], target: .zero, apertureRadius: 0.01)
    let end = Camera(eye: [0, 0, -1], target: .zero, apertureRadius: 0.03, focusDistance: 0.5)
    let track = CameraTrack([CameraKey(0, start), CameraKey(2, end)])
    var doc = study()
    doc.animation = Clip("Orbit", duration: 2, tracks: [], camera: track)
    let restored = try Document.read(doc.encoded())
    let mid = try restored.pose(at: 1).camera
    #expect(abs(mid.eye.length - 2) < 0.00001)
    #expect(abs(mid.eye.z) < 0.00001)
    #expect(abs((mid.apertureRadius ?? 0) - 0.02) < 0.00001)
    #expect(abs((mid.focusDistance ?? 0) - 1.75) < 0.00001)
    #expect(try restored.pose(at: 2).camera == end)
    #expect(try restored.pose(at: 2, looping: true).camera == start)
    for c in [start, mid, end, Camera(eye: [-2, 5, -7], up: [1, 1, 1])] {
        #expect((c.orientation.rotate([0, 0, -1]) - c.forward).length < 0.00001)
        #expect((c.orientation.rotate([0, 1, 0]) - c.vertical).length < 0.00001)
    }
    var invalid = track
    invalid.keys[1].time = 0
    #expect(throws: SceneError.self) { try invalid.validate(duration: 2) }
}

@Test func environmentHistoryRetainsEmbeddedImage() throws {
    let map = try EnvironmentMap.softboxes()
    var editor = try Editor(study())
    try editor.apply([.environment(map)])
    var adjusted = map
    for intensity: Float in [0.5, 0.7, 1.25] {
        adjusted.intensity = intensity
        try editor.apply([.environment(adjusted)], group: "environment.intensity")
    }
    let loaded = try Document.read(editor.document.encoded())
    #expect(loaded.scene.environment == adjusted)
    editor.undo()
    #expect(editor.document.scene.environment == map)
    editor.undo()
    #expect(editor.document.scene.environment == nil)
    editor.redo()
    #expect(editor.document.scene.environment == map)
    var invalid = adjusted
    invalid.intensity = -1
    #expect(throws: SceneError.self) { try editor.apply([.environment(invalid)]) }
    #expect(editor.document.scene.environment == map)
}
