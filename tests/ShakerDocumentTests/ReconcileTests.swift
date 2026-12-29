import Foundation
import Physics
import ShakerAnimation
import ShakerDocument
import ShakerGeometry
import ShakerScene
import Testing

private func cabinet(_ height: Float = 0.4, _ mass: Float = 1) -> Scene {
    Scene("Cabinet") {
        Node("shelf") {
            Vase(height: height).oak().varnished().physical(mass: mass).positioned([height, 0, 0])
            Node("book")
        }
        Node("back")
    }
}

@Test func incrementalSceneKeepsUnrelatedVisualEditsAcrossSave() throws {
    let path = "shelf/vase"
    var setup = try Editor(Document(cabinet(), sources: ["Scene.swift": "initial"]))
    try setup.apply([
        .set(path: path, field: "geometry.height", value: 0.5),
        .set(path: path, field: "geometry.neck", value: 0.055),
        .set(path: path, field: "system.Physics.RigidBody.friction", value: 0.8),
        .set(path: path, field: "material.layer.0", value: 0.25),
        .set(path: path, field: "position.z", value: 2),
        .remove(path: "shelf/book"),
        .add(parent: "shelf", node: Node("keepsake")),
        .add(parent: nil, node: Node("lamp")),
        .rename(path: path, name: "Hand painted"),
        .hide(path: "back", hidden: true),
    ])
    let file = try setup.document.encoded()
    var editor = try Editor(Document.read(file))
    try editor.select(path)
    var next = cabinet(0.6, 2)
    next.roots.reverse()
    try editor.apply([.reconcile(scene: next, swift: "taller")])
    #expect(editor.document.generatedScene == next)
    #expect(editor.document.scene.roots.map(\.id) == ["back", "shelf", "lamp"])
    #expect(editor.document.scene.roots.first?.hidden == true)
    #expect(editor.document.scene.node(at: "shelf")?.children.map(\.id) == ["vase", "keepsake"])
    let pot = try #require(editor.selected)
    #expect(pot.name == "Hand painted")
    #expect(pot.transform.position == [0.6, 0, 2])
    #expect(pot.material.layers.first?.amount == 0.25)
    #expect(pot.component(RigidBody.type)?["mass"] == 2)
    #expect(pot.component(RigidBody.type)?["friction"] == 0.8)
    #expect(pot.geometry == .vase(Vase(height: 0.6, neck: 0.055)))
    let accepted = editor.document
    editor.undo()
    #expect(editor.document == setup.document)
    editor.redo()
    #expect(editor.document == accepted)
    try editor.apply([.reconcile(scene: cabinet(0.8), swift: "again")])
    #expect(editor.selected?.name == "Hand painted")
    try editor.apply([.rebuild(scene: next, swift: "reset")])
    #expect(editor.document.scene == next)
    #expect(editor.document.generatedScene == next)
    #expect(editor.selection == path)
}

@Test func incrementalBuildDoesNotOverwriteAnAddedNodeOrOrphanAnimation() throws {
    var editor = try Editor(Document(cabinet(), sources: ["Scene.swift": "initial"]))
    try editor.apply([.add(parent: "shelf", node: Node("new"))])
    let before = editor.document
    var collision = cabinet()
    collision.roots[0].children.append(Node("new"))
    #expect(throws: SceneError.duplicateID("new")) {
        try editor.apply([.reconcile(scene: collision, swift: "conflict")])
    }
    #expect(editor.document == before)
    var duplicate = cabinet()
    duplicate.roots.append(Node("shelf"))
    #expect(throws: SceneError.duplicateID("shelf")) {
        try editor.apply([.reconcile(scene: duplicate, swift: "duplicate")])
    }
    #expect(editor.document == before)
    try editor.apply([.remove(path: "shelf/book")])
    var invalid = cabinet()
    invalid.roots[0].children[1].geometry = .sphere(radius: -1)
    let revision = editor.revision
    #expect(throws: (any Error).self) {
        try editor.apply([.reconcile(scene: invalid, swift: "invalid suppressed geometry")])
    }
    #expect(editor.revision == revision)
    try editor.apply([
        .animate(Clip("Slide", duration: 2, tracks: [])),
        .key(path: "shelf/vase", target: .property("position.x"), time: 1, value: 1),
    ])
    let animated = editor.document
    #expect(throws: (any Error).self) {
        try editor.apply([.reconcile(scene: Scene("Empty") {}, swift: "removed")])
    }
    #expect(editor.document == animated)
}

@Test func oldSceneFilesAcquireBaselineWithoutExecutingSource() throws {
    let data = try Document(cabinet(), sources: ["Scene.swift": "old"]).encoded()
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    object.removeValue(forKey: "generatedScene")
    var editor = try Editor(Document.read(JSONSerialization.data(withJSONObject: object)))
    #expect(editor.document.generatedScene == nil)
    try editor.apply([.reconcile(scene: cabinet(0.7), swift: "adopt")])
    #expect(editor.document.generatedScene == cabinet(0.7))
    editor.undo()
    #expect(editor.document.generatedScene == nil)
}

@Test func rebuildingAcrossPlatformsKeepsEditedTransformsDespiteRounding() throws {
    let x: Float = -0.10813236
    var base = cabinet()
    base.roots[0].transform.position = [x, x, 0]
    base.roots[0].transform.rotation = Quaternion(axis: [0, 1, 0], radians: 0.7)
    var editor = try Editor(Document(base, sources: ["Scene.swift": "same"]))
    var edited = base.roots[0].transform
    edited.position.x = -0.12
    edited.rotation = .identity
    try editor.apply([.transform(path: "shelf", transform: edited)])
    var incoming = base
    incoming.roots[0].transform.position = [-0.10813238, x.nextUp, 0]
    incoming.roots[0].transform.rotation.scalar = base.roots[0].transform.rotation.scalar.nextUp
    let transform = incoming.roots[0].transform
    var revision = editor
    try editor.apply([.reconcile(scene: incoming, swift: "same")])
    #expect(editor.document.scene.roots[0].transform.position == [-0.12, x.nextUp, 0])
    #expect(editor.document.scene.roots[0].transform.rotation == .identity)
    #expect(editor.document.generatedScene == incoming)
    try revision.apply([.reconcile(scene: incoming, swift: "changed")])
    #expect(revision.document.scene.roots[0].transform == transform)
}
