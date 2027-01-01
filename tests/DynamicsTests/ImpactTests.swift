import Destruction
import Physics
import ShakerGeometry
import ShakerScene
import Testing

@Test func shardVolumeAndNormals() throws {
    for vase in [Vase(), Vase(base: 0.10, neck: 0.08, bulge: 0, segments: 17)] {
        let expected = try #require(try vase.node.mesh()).inspect().signedVolume
        let pieces = try FractureSystem.fragments(vase, pieces: 7)
        #expect(pieces.count == 21)
        var total = 0.0
        for shard in pieces {
            let mesh = try shard.mesh()
            let report = mesh.inspect()
            #expect(report.closedAndOriented)
            #expect(report.signedVolume > 0)
            total += report.signedVolume
            for i in stride(from: 0, to: mesh.indices.count, by: 3) {
                let a = mesh.vertices[Int(mesh.indices[i])]
                let b = mesh.vertices[Int(mesh.indices[i + 1])]
                let c = mesh.vertices[Int(mesh.indices[i + 2])]
                if dot(cross(b.position - a.position, c.position - a.position), a.normal + b.normal + c.normal)
                    <= 0
                {
                    Issue.record("A fracture face has reversed normals")
                    break
                }
            }
        }
        #expect(abs(total / expected - 1) < 0.0001)
    }
}

private func counterScene(_ body: Node) -> Scene {
    Scene("Still life") {
        Node("floor", geometry: .box(size: [12, 0.1, 12])).positioned([0, -0.05, 0]).collider()
        Node("counter", geometry: .box(size: [1, 0.08, 0.8])).positioned([0, 0.86, 0]).oak().collider()
        body.positioned([0.32, 0.9, 0])
    }
}

@Test func knockVaseOffCounter() throws {
    let model = Vase().physical(mass: 0.65).destructible()
    let authored = counterScene(model)
    var world = try PhysicsWorld(authored, systems: [FractureSystem()])
    for _ in 0..<120 { try world.step() }
    let initial = try #require(world.scene.node(at: "vase"))
    #expect(abs(initial.transform.position.y - 0.9) < 0.0001)
    try world.applyImpulse([1.25, 0, 0], to: "vase")
    var breakingImpact: Impact?
    for _ in 0..<180 {
        try world.step()
        if world.scene.node(at: "vase") == nil {
            breakingImpact = world.impacts.first
            break
        }
    }
    let event = try #require(breakingImpact)
    #expect(event.surface == "floor")
    #expect(event.energy > 0.8)
    #expect(world.scene.roots.count == 23)
    var mass: Float = 0
    for shard in world.scene.roots.dropFirst(2) {
        mass += try #require(shard.component(RigidBody.type)?["mass"])
        #expect(shard.component(Brittle.type) == nil)
    }
    #expect(abs(mass - 0.65) < 0.00001)
    for _ in 0..<120 { try world.step() }
    for node in world.scene.roots.dropFirst(2) {
        let mesh = try #require(try node.mesh())
        let moved = try mesh.transformed(by: node.transform)
        #expect(moved.bounds.minimum.y >= -0.0001)
    }
    while world.tick < 720 { try world.step() }
    let settled = world.scene
    var eventCount = 0
    for _ in 0..<120 {
        try world.step()
        eventCount += world.impacts.count
    }
    #expect(eventCount == 0)
    for shard in settled.roots.dropFirst(2) {
        let pose = world.scene.node(at: shard.id)?.transform
        #expect(pose == shard.transform)
    }
    let shard = settled.roots[2]
    try world.applyImpulse([0, 0.01, 0], to: shard.id)
    try world.step()
    let moved = world.scene.node(at: shard.id)?.transform
    #expect(moved != shard.transform)
    #expect(authored == counterScene(model))
    #expect(try PhysicsWorld(authored).scene == authored)
}

@Test func intactWithoutDestructionAndBelowThreshold() throws {
    for model in [Vase().physical(mass: 0.5), Vase().destructible(energy: 100).physical(mass: 0.5)] {
        var world = try PhysicsWorld(counterScene(model), systems: [FractureSystem()])
        try world.applyImpulse([0.9, 0, 0], to: "vase")
        #expect(world.velocity(of: "vase") == [1.8, 0, 0])
        var hit = false
        for _ in 0..<180 {
            try world.step()
            hit = hit || world.impacts.contains { $0.surface == "floor" }
        }
        #expect(hit)
        #expect(world.scene.node(at: "vase") != nil)
    }
}

@Test func customProfileShatters() throws {
    let vase = Vase()
    let round = (0...32).map { i -> Float in
        let t = Float(i) / 32
        return vase.base + (vase.neck - vase.base) * t + 8 * vase.bulge * t * (1 - t)
    }
    for samples in [round, Array(repeating: Float(0.1), count: 33), [0.074, 0.13, 0.053]] {
        let resolved = try vase.sampled(samples)
        let mesh = try #require(try resolved.node.mesh())
        let shards = try FractureSystem.fragments(resolved, pieces: 8)
        var volume = 0.0
        for shard in shards {
            let report = try shard.mesh().inspect()
            #expect(report.closedAndOriented)
            volume += report.signedVolume
        }
        #expect(abs(volume / mesh.inspect().signedVolume - 1) < 0.0001)
    }
    var world = try PhysicsWorld(
        counterScene(try vase.sampled(round).physical(mass: 0.65).destructible()), systems: [FractureSystem()])
    try world.applyImpulse([1.25, 0, 0], to: "vase")
    for _ in 0..<120 { try world.step() }
    #expect(world.scene.node(at: "vase") == nil)
}

@Test func editableVaseMassControlsMotion() throws {
    struct CeramicVase: Model {
        @SceneInput("weight", "Weight", 0.01...10, unit: "kg") var weight: Float = 0.65

        var node: Node {
            Vase()
                .physical(mass: self.weight)
                .destructible()
        }
    }
    var vessel = CeramicVase()
    let light = vessel.node
    vessel.weight = 10
    let heavy = vessel.node
    #expect(light.component(RigidBody.type)?["mass"] == 0.65)
    #expect(heavy.component(RigidBody.type)?["mass"] == 10)
    #expect(heavy.component(Brittle.type) == light.component(Brittle.type))
    for (model, breaks) in [(light, true), (heavy, false)] {
        var world = try PhysicsWorld(counterScene(model), systems: [FractureSystem()])
        try world.applyImpulse([1.25, 0, 0], to: "vase")
        for _ in 0..<120 { try world.step() }
        #expect((world.scene.node(at: "vase") == nil) == breaks)
    }
}
