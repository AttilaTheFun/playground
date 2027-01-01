import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerScene
import Testing

@Test func hierarchyAndMaterialOrder() throws {
    let scene = Scene("Study") {
        Node("shelf") {
            for i in 0..<3 {
                Vase().identified("pot-\(i)").positioned([Float(i), 0, 0]).steel().rusty().wet()
            }
        }.dusty()
    }
    try scene.validate()
    let pot = try #require(scene.node(at: "shelf/pot-1"))
    #expect(pot.transform.position == [1, 0, 0])
    #expect(pot.material.layers.map(\.finish) == [.rust, .wet, .dust])
    let point: Vector3 = [0.01, 0.8, 0]
    let top: Vector3 = [0, 1, 0]
    let sample = pot.material.sample(at: point, normal: top)
    let reversed = Vase().steel().rusty().dusty().wet().material.sample(at: point, normal: top)
    #expect(sample.isValid && reversed.isValid)
    #expect(sample.roughness > reversed.roughness)
    let mesh = try #require(try pot.mesh())
    #expect(mesh.inspect().closedAndOriented)
}

@Test func parametricDocument() throws {
    struct Sound: SystemModifier {
        @SceneInput("gain", "Gain", 0...1, unit: "") var gain: Float = 0.5
        var component: Component { Component("sounds.ring", [$gain]) }
    }
    let original = Scene("Study") { Vase().system(Sound()) }
    var scene = try JSONDecoder().decode(Scene.self, from: JSONEncoder().encode(original))
    #expect(scene == original)
    try scene.edit("vase") { node in
        guard case .vase(var v) = node.geometry else { throw SceneError.invalidNode(node.id) }
        try v.set("height", value: 0.73)
        node.geometry = .vase(v)
    }
    let edited = try #require(scene.node(at: "vase"))
    #expect(edited.component("sounds.ring")?["gain"] == 0.5)
    #expect(try edited.mesh()?.bounds.maximum.y == 0.73)
    #expect(try original.node(at: "vase")?.mesh()?.bounds.maximum.y == 0.38)
    let snapshot = scene
    #expect(throws: SceneError.self) {
        try scene.edit("vase") { node in
            node.name = "discard"
            throw SceneError.invalidNode(node.id)
        }
    }
    #expect(snapshot == scene)
    try scene.validate()
}

@Test func vaseKernelContract() throws {
    var v = Vase(height: 3, base: 2, neck: 1, bulge: 0.5)
    let original = try v.profile(rings: 2)
    #expect(original[1].x == 2 && original[2].x == 2 && original[3].x == 1)
    let edited = try v.profile(rings: 2) { t, base, neck, bulge in
        base + (neck - base) * t + bulge * 8 * t * (1 - t)
    }
    #expect(edited[1].x == 2 && edited[2].x == 2.5 && edited[3].x == 1)
    #expect(throws: SceneError.invalidField("radius")) { try v.profile { _, _, _, _ in .nan } }
    #expect(throws: SceneError.invalidField("segments")) { try v.set("segments", value: 42.5) }
    #expect(v.segments == 48)
    #expect(throws: SceneError.duplicateID("vase")) {
        try Scene("Two") {
            Vase()
            Vase()
        }.validate()
    }
}

@Test func validFinishes() {
    for p in Material.Pattern.allCases {
        var m = Material("Material", [1, 0.3, 0.1], pattern: p)
        for f in Material.Finish.allCases {
            m = m.applying(f, amount: 1)
            #expect(m.sample(at: [-0.1, 0, 0.95], normal: [0, 1, 0]).isValid)
        }
    }
}

@Test func weatheringIsStableAndVariesInObjectSpace() throws {
    let steel = Vase().steel().material
    let dry = Vase().steel().rusty(amount: 0.5).material
    let wet = Vase().steel().rusty(amount: 0.5).wet().material
    var low: Float = 1
    var high: Float = 0
    for i in 0..<64 {
        let p = Vector3(Float(i) * 0.017, 0.12, 0.02)
        let n = Vector3(0, 1, 0)
        let s = dry.sample(at: p, normal: n)
        #expect(s.isValid)
        #expect(s == dry.sample(at: p, normal: n))
        #expect(wet.sample(at: p, normal: n).roughness < s.roughness)
        #expect(steel.sample(at: p, normal: n).metallic == 1)
        low = min(low, s.metallic)
        high = max(high, s.metallic)
    }
    #expect(low == 0 && high == 1)
}
