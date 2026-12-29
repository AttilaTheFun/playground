import Destruction
import Physics
import ShakerGeometry
import ShakerScene
import Testing

private func pellet(_ id: String, _ center: Vector3, mass: Float = 1) -> Node {
    Node(id, geometry: .sphere(radius: 0.01, segments: 12, rings: 8)).positioned(center).physical(
        mass: mass, bounce: 1)
}
@Test func elasticContactExchangesMomentum() throws {
    for reverse in [false, true] {
        let moving = pellet("moving", [-0.4, 0, 0])
        let target = pellet("target", [0, 0, 0])
        var world = try PhysicsWorld(Scene("Pair") { reverse ? [moving, target] : [target, moving] }, gravity: 0)
        try world.applyImpulse([96, 0, 0], to: "moving")
        try world.step()
        #expect(world.impacts.count == 2)
        #expect(try #require(world.velocity(of: "target")).x == 96)
        #expect(try #require(world.velocity(of: "moving")).length < 0.0001)
        #expect(try abs(#require(world.scene.node(at: "target")).transform.position.x - 0.42) < 0.0001)
        try world.step()
        #expect(world.impacts.isEmpty)
    }
}

@Test func fastArrowStrikesSurfaceAndSkipsDecor() throws {
    let arrow = Node("arrow", geometry: .cylinder(radius: 0.004, height: 0.32))
        .rotated(-Float.pi / 2, around: [0, 0, 1]).positioned([-0.54, 0.23, 0])
        .physical(mass: 0.025).contactSphere(radius: 0.005, at: [0, 0.16, 0])
    let authored = Scene("Shot") {
        Vase().identified("decoration").positioned([-0.25, 0, 0])
        Vase().physical(mass: 0.76).destructible()
        arrow
    }
    var world = try PhysicsWorld(authored, gravity: 0, systems: [FractureSystem()])
    try world.applyImpulse([2.5, 0, 0], to: "arrow")
    try world.step()
    let hit = try #require(world.impacts.first { $0.body == "vase" })
    #expect(hit.surface == "arrow")
    #expect(hit.point.x < -0.09)
    #expect(hit.energy > 1)
    #expect(world.scene.node(at: "vase") == nil)
    #expect(world.scene.node(at: "decoration") == authored.node(at: "decoration"))
    #expect(world.scene.roots.count == 23)
    #expect(authored.node(at: "vase") != nil)
}
@Test func neckIsOpen() throws {
    var world = try PhysicsWorld(
        Scene("Drop") {
            Vase().physical(mass: 0.65)
            pellet("ball", [0, 0.5, 0])
        }, gravity: 0)
    try world.applyImpulse([0, -36, 0], to: "ball")
    try world.step()
    #expect(world.impacts.isEmpty)
    try world.step()
    let contact = try #require(world.impacts.first { $0.body == "ball" })
    #expect(abs(contact.point.y - 0.005) < 0.0001)
    #expect(contact.normal.y > 0.99)
}

@Test func tipTraversesMovingBladeArc() throws {
    let blade = Node("blade", geometry: .box(size: [0.6, 0.016, 0.01])).physical(mass: 1).contactSphere(
        radius: 0.012, at: [0.3, 0, 0])
    let target = Node("block", geometry: .box(size: [0.05, 0.03, 0.03])).positioned([0.29, 0.063, 0]).physical(
        mass: 1)
    var world = try PhysicsWorld(
        Scene("Swing") {
            blade
            target
        }, gravity: 0)
    try world.applyImpulse([0, 1.2, 0], to: "blade", at: [0.3, 0, 0])
    try world.applyImpulse([0, -1.2, 0], to: "blade", at: [-0.3, 0, 0])
    try world.step()
    let strike = try #require(world.impacts.first { $0.body == "block" })
    #expect(strike.normal.y > 0.99)
    #expect(try #require(world.velocity(of: "block")).y > 0)
    #expect(strike.angularVelocity.length > 0)
}

@Test func movingBoxesUseSweptBounds() throws {
    let block = Node("moving", geometry: .box(size: [0.12, 0.18, 0.04])).physical(mass: 2, bounce: 1)
    let scene = Scene("Boxes") {
        block.positioned([-0.39, 0, 0])
        block.identified("target")
        block.identified("miss").positioned([-0.26, 0, 0.041])
    }
    var world = try PhysicsWorld(scene, gravity: 0)
    try world.applyImpulse([180, 0, 0], to: "moving")
    try world.step()
    #expect(world.impacts.count == 2)
    #expect(try #require(world.velocity(of: "target")).x == 90)
    #expect(world.velocity(of: "miss") == .zero)
}

@Test func cumulativeDamageThroughThreeContacts() throws {
    let base = Vase().physical(mass: 25).destructible(health: 48)
    let scene = Scene("Study") {
        base
        pellet("a", [-0.131, 0.19, -0.026], mass: 0.1)
        pellet("b", [-0.225, 0.19, 0.026], mass: 0.1)
        pellet("c", [-0.325, 0.19, 0], mass: 0.1)
    }
    var world = try PhysicsWorld(scene, gravity: 0, systems: [FractureSystem()])
    for id in ["a", "b", "c"] { try world.applyImpulse([0.2, 0, 0], to: id) }
    var hits = 0
    var previous: Float = 48
    var marks = 0
    for _ in 0..<17 {
        try world.step()
        guard world.impacts.contains(where: { $0.body == "vase" }) else { continue }
        hits += 1
        if hits < 3 {
            let current = try #require(world.scene.node(at: "vase"))
            let remaining = try #require(Durability(node: current)).remaining
            #expect(remaining < previous && remaining > 0)
            #expect(current.children.count > marks)
            for crack in current.children {
                let mesh = try #require(try crack.mesh())
                #expect(mesh.inspect().closedAndOriented)
            }
            previous = remaining
            marks = current.children.count
        }
    }
    #expect(hits == 3)
    #expect(world.scene.node(at: "vase") == nil)
    #expect(world.scene.roots.count == 24)
    #expect(Durability(node: base)?.remaining == 48)
    #expect(base.children.isEmpty)
}

@Test func healthDoesNotAddPhysicsOrRepeatSupportDamage() throws {
    let prop = Vase().destructible(health: 100)
    #expect(prop.component(RigidBody.type) == nil)
    #expect(Vase().node.components.isEmpty)
    var world = try PhysicsWorld(
        Scene("Landing") {
            Node("floor", geometry: .box(size: [2, 0.1, 2])).positioned([0, -0.05, 0]).collider()
            prop.physical(mass: 0.15, bounce: 0).positioned([0, 0.25, 0])
        }, systems: [FractureSystem()])
    var contacts = 0
    for _ in 0..<240 {
        try world.step()
        contacts += world.impacts.count
    }
    #expect(contacts == 1)
    let node = try #require(world.scene.node(at: "vase"))
    let d = try #require(Durability(node: node))
    #expect(d.remaining < 70 && d.remaining > 55)
    #expect(!node.children.isEmpty)
}

@Test func scheduledBodiesEnterOnTheChosenBoundary() throws {
    let start = Vector3(-1, 1.2, 0)
    let target = Vector3(0, 1.2, 0)
    let velocity = try Launch.aimed(from: start, at: target, speed: 10)
    let shot = pellet("brass", start).launched(velocity: velocity, atTick: 9)
    var world = try PhysicsWorld(Scene("Shot") { shot })
    for _ in 0..<9 {
        #expect(world.velocity(of: "brass") == nil)
        #expect(world.scene.roots.isEmpty)
        try world.step()
    }
    #expect(world.scene.roots == [shot])
    #expect(world.velocity(of: "brass") == velocity)
    for _ in 0..<12 { try world.step() }
    let ball = try #require(world.scene.node(at: "brass"))
    #expect((ball.transform.position - target).length < 1e-5)
    #expect(Launch(.zero).component.fields.count == 3)
    var immediate = shot
    immediate.components[1].fields[3].value = 0
    let instant = try PhysicsWorld(Scene("Instant") { immediate })
    #expect(instant.scene.roots == [immediate])
}

@Test func invalidTrajectoriesRejected() throws {
    for speed: Float in [0, -2, .infinity, .nan, 0.000001] {
        #expect(throws: SceneError.self) { try Launch.aimed(from: .zero, at: .one, speed: speed) }
    }
    #expect(throws: SceneError.self) { try Launch.aimed(from: .zero, at: .zero, speed: 10) }
    let shot = pellet("ball", .zero).launched(velocity: .one, atTick: -1)
    #expect(throws: SceneError.self) { try PhysicsWorld(Scene("Invalid") { shot }) }
}

@Test func sphericalRollingIgnoresVisualTessellation() throws {
    func roll(_ sides: Int, _ rings: Int) throws -> [Transform] {
        let floor = Node("floor", geometry: .box(size: [10, 0.2, 10])).positioned([0, -0.1, 0]).collider()
        let ball = Node("ball", geometry: .sphere(radius: 0.05, segments: sides, rings: rings))
            .positioned([0, 0.05, 0]).physical(mass: 0.02).launched(velocity: [1, 0, 0.2])
        var world = try PhysicsWorld(
            Scene("Roll") {
                floor
                ball
            })
        var poses: [Transform] = []
        for _ in 0..<120 {
            try world.step()
            let pose = try #require(world.scene.node(at: "ball")?.transform)
            #expect(abs(pose.position.y - 0.05) < 1e-6)
            poses.append(pose)
        }
        return poses
    }
    let low = try roll(7, 5)
    let high = try roll(32, 16)
    #expect(low == high)
    #expect(try #require(low.last).position.x > 0.3)
}
