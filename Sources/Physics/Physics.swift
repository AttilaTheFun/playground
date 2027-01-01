import Foundation
import ShakerGeometry
import ShakerScene

public struct RigidBody: SystemModifier {
    public static let type = "Physics.RigidBody"
    @SceneInput("mass", "Mass", 0.00001...1_000_000, unit: "kg") public var mass: Float = 1
    @SceneInput("bounce", "Restitution", 0...1, unit: "") public var bounce: Float = 0.2
    @SceneInput("friction", "Friction", 0...2, unit: "") public var friction: Float = 0.42

    public init(mass: Float, bounce: Float = 0.2, friction: Float = 0.42) {
        self.mass = mass
        self.bounce = bounce
        self.friction = friction
    }
    public var component: Component { Component(Self.type, [$mass, $bounce, $friction]) }
}

public struct StaticCollider: SystemModifier {
    public static let type = "Physics.StaticBox"
    public init() {}
    public var component: Component { Component(Self.type, []) }
}

extension Model {
    public func physical(mass: Float, bounce: Float = 0.2, friction: Float = 0.42) -> Node {
        system(RigidBody(mass: mass, bounce: bounce, friction: friction))
    }
    public func collider() -> Node { system(StaticCollider()) }
}

public struct Impact: Sendable {
    public let body: String
    public let surface: String
    public let point: Vector3
    public let normal: Vector3
    public let velocity: Vector3
    public let angularVelocity: Vector3
    public let mass: Float
    public let energy: Float
}

public struct Spawn: Sendable {
    public var node: Node
    public var velocity: Vector3
    public var angularVelocity: Vector3
    public init(_ node: Node, velocity: Vector3, angularVelocity: Vector3) {
        self.node = node
        self.velocity = velocity
        self.angularVelocity = angularVelocity
    }
}

public protocol ImpactSystem: Sendable {
    /// Return nil for an unchanged body, or its replacement bodies.
    func replacements(for node: Node, impact: Impact) throws -> [Spawn]?
}

struct Support: Sendable {
    var id: String
    var minimum: Vector3
    var maximum: Vector3
}

struct Body: Sendable {
    var node: Node
    var center: Vector3
    var origin: Vector3
    var offsets: [Vector3]
    var collision: CollisionShape
    var ballRadius: Float?
    var family: String?
    var mass: Float
    var bounce: Float
    var friction: Float
    var inertia: Float
    var velocity: Vector3
    var angularVelocity: Vector3
    var resting = false
    var contact: String?
    var ticksWithoutSupport = 0
    var anchor: (position: Vector3, rotation: Quaternion)?
    var quietTicks = 0

    init(_ spawn: Spawn) throws {
        node = spawn.node
        let id = spawn.node.id
        guard let component = spawn.node.component(RigidBody.type),
            let m = component["mass"], let e = component["bounce"], let f = component["friction"],
            component == RigidBody(mass: m, bounce: e, friction: f).component,
            (0.00001...1_000_000).contains(m), (0...1).contains(e), (0...2).contains(f),
            let mesh = try spawn.node.mesh(), spawn.velocity.finite, spawn.angularVelocity.finite
        else {
            throw SceneError.invalidComponent(id)
        }
        mass = m
        bounce = e
        friction = f
        velocity = spawn.velocity
        angularVelocity = spawn.angularVelocity
        // A diagonal scalar approximation to box inertia, around the bounds center.
        let transform = spawn.node.transform
        let bounds = mesh.bounds
        collision = try CollisionShape(node: node, mesh: mesh, bounds: bounds)
        // The support point of a round body is independent of its visual
        // tessellation. Odd segment counts can even bias mesh.bounds.center.
        let scale = transform.scale
        if case .sphere(let radius, _, _) = node.geometry,
            abs(scale.x) == abs(scale.y), abs(scale.y) == abs(scale.z), node.subdivision == 0
        {
            let r = radius * abs(scale.x)
            ballRadius = r
            center = transform.position
            origin = .zero
            offsets = []
            inertia = max(1e-12, 0.4 * m * r * r)
            if var tip = collision.tip {
                tip.offset += bounds.center * scale
                collision.tip = tip
                collision.radius = max(r, tip.offset.length + tip.radius)
            }
            return
        }
        center = transform.point(bounds.center)
        origin = transform.scale * bounds.center
        let dimension = bounds.size * transform.scale
        inertia = max(1e-12, m * dimension.lengthSquared / 18)
        var unique = Set<Vector3>()
        offsets = []
        for vertex in mesh.vertices where unique.insert(vertex.position).inserted {
            offsets.append(transform.scale * (vertex.position - bounds.center))
        }
    }

    mutating func impulse(_ impulse: Vector3, arm: Vector3) {
        velocity += impulse / mass
        angularVelocity += cross(arm, impulse) / inertia
        resting = false
    }

    func inverseEffectiveMass(_ arm: Vector3, _ normal: Vector3) -> Float {
        1 / mass + cross(arm, normal).lengthSquared / inertia
    }

    mutating func step(dt: Float, gravity: Float, supports: [Support]) -> Impact? {
        if resting { return nil }
        ticksWithoutSupport += 1
        if ticksWithoutSupport > 2 {
            contact = nil
            anchor = nil
        }
        velocity.y -= gravity * dt
        let previous = center
        center += velocity * dt
        let speed = angularVelocity.length
        if speed > 0 {
            let delta = Quaternion(axis: angularVelocity / speed, radians: speed * dt)
            node.transform.rotation = delta * node.transform.rotation
        }
        let q = node.transform.rotation
        defer { node.transform.position = center - q.rotate(origin) }
        // Resolve the highest supporting top face. Average coplanar contacts
        // to avoid applying a spurious torque to an upright, flat foot.
        for s in supports {
            let top = s.maximum.y
            if previous.y < top - 0.0001 { continue }
            var lowest = Float.infinity
            var arm = Vector3.zero
            var count = 0
            if let radius = ballRadius {
                let dx = max(s.minimum.x, min(s.maximum.x, center.x)) - center.x
                let dz = max(s.minimum.z, min(s.maximum.z, center.z)) - center.z
                let square = radius * radius - dx * dx - dz * dz
                guard square >= 0 else { continue }
                arm = Vector3(dx, -square.squareRoot(), dz)
                lowest = center.y + arm.y
                guard lowest <= top else { continue }
                count = 1
            }
            for offset in offsets {
                let r = q.rotate(offset)
                let p = center + r
                guard p.x >= s.minimum.x, p.x <= s.maximum.x,
                    p.z >= s.minimum.z, p.z <= s.maximum.z, p.y <= top
                else { continue }
                if p.y < lowest - 0.00001 {
                    lowest = p.y
                    count = 1
                    arm = r
                } else if p.y <= lowest + 0.00001 {
                    lowest = min(lowest, p.y)
                    count += 1
                    arm += r
                }
            }
            guard count > 0 else { continue }
            center.y += top - lowest
            arm /= Float(count)
            let normal: Vector3 = [0, 1, 0]
            let incoming = velocity + cross(angularVelocity, arm)
            if incoming.y >= 0 { continue }
            let justLanded = contact != s.id
            contact = s.id
            ticksWithoutSupport = 0
            let effective = inverseEffectiveMass(arm, normal)
            let energy = incoming.y * incoming.y / (2 * effective)
            let restitution: Float = incoming.y < -0.25 ? bounce : 0
            let magnitude = -(1 + restitution) * incoming.y / effective
            impulse(normal * magnitude, arm: arm)
            let contact = velocity + cross(angularVelocity, arm)
            let tangent = Vector3(contact.x, 0, contact.z)
            if tangent.lengthSquared > 0 {
                let dir = tangent.normalized()
                let maxImpulse = tangent.length / inverseEffectiveMass(arm, dir)
                impulse(-dir * min(maxImpulse, magnitude * friction), arm: arm)
            }
            angularVelocity *= max(0, 1 - 5 * dt)
            // A curved fragment can alternate between two neighbouring support
            // points. Measure drift over a time window so contact jitter settles
            // without freezing a slowly rolling or sliding object in one tick.
            if !justLanded, let anchor,
                (center - anchor.position).length < 0.003,
                abs(dot(q.vector, anchor.rotation.vector) + q.scalar * anchor.rotation.scalar) > 0.9992
            {
                quietTicks += 1
            } else {
                anchor = (center, q)
                quietTicks = 0
            }
            if quietTicks >= 24 {
                velocity = .zero
                angularVelocity = .zero
                resting = true
            }
            guard justLanded, incoming.y < -0.18 else { return nil }
            return Impact(
                body: node.id, surface: s.id, point: center + arm, normal: normal, velocity: velocity,
                angularVelocity: angularVelocity, mass: mass, energy: energy)
        }
        return nil
    }
}

/// Fixed-step preview of root-level rigid objects with horizontal supports.
/// State belongs to this simulation. The authored scene remains untouched.
public struct PhysicsWorld: Sendable {
    public static let timeStep: Float = 1 / 120
    public private(set) var scene: Scene
    public private(set) var tick = 0
    public private(set) var impacts: [Impact] = []
    private var bodies: [Body] = []
    private var scheduled: [Int: [Body]] = [:]
    private var supports: [Support] = []
    private let systems: [any ImpactSystem]
    private let gravity: Float

    public init(_ scene: Scene, gravity: Float = 9.81, systems: [any ImpactSystem] = []) throws {
        try scene.validate()
        guard gravity.isFinite, gravity >= 0 else { throw SceneError.invalidField("gravity") }
        self.scene = scene
        self.systems = systems
        self.gravity = gravity
        var inactive: Set<String> = []
        try scene.visit { path, node in
            let dynamic = node.component(RigidBody.type) != nil
            let fixed = node.component(StaticCollider.type) != nil
            guard dynamic || fixed else { return }
            guard path == node.id, dynamic != fixed else { throw SceneError.invalidComponent(path) }
            if dynamic {
                let launch = try Launch.read(node)
                let body = try Body(Spawn(node, velocity: launch.velocity, angularVelocity: .zero))
                if launch.tick == 0 {
                    bodies.append(body)
                } else {
                    scheduled[launch.tick, default: []].append(body)
                    inactive.insert(node.id)
                }
            } else {
                guard case .box(let size, _, _) = node.geometry, node.transform.rotation == .identity,
                    size.finite, size.x > 0, size.y > 0, size.z > 0
                else { throw SceneError.invalidComponent(path) }
                let scale = node.transform.scale
                let half = size * Vector3(abs(scale.x), abs(scale.y), abs(scale.z)) / 2
                let p = node.transform.position
                supports.append(Support(id: node.id, minimum: p - half, maximum: p + half))
            }
        }
        if !inactive.isEmpty { self.scene.roots.removeAll { inactive.contains($0.id) } }
        supports.sort { $0.maximum.y > $1.maximum.y }
    }

    public mutating func applyImpulse(_ impulse: Vector3, to id: String, at point: Vector3? = nil) throws {
        guard let i = bodies.firstIndex(where: { $0.node.id == id }) else { throw SceneError.missingNode(id) }
        guard impulse.finite, point?.finite != false else { throw SceneError.invalidField("impulse") }
        let center = bodies[i].center
        bodies[i].anchor = nil
        bodies[i].impulse(impulse, arm: (point ?? center) - center)
    }
    public func velocity(of id: String) -> Vector3? { bodies.first { $0.node.id == id }?.velocity }

    public mutating func step() throws {
        var next: [Body] = []
        var events: [Impact] = []
        var replacements: [String: [Node]] = [:]
        var advanced = bodies
        var contacts = [Int: [Impact]]()
        for i in advanced.indices {
            if let event = advanced[i].step(dt: Self.timeStep, gravity: gravity, supports: supports) {
                contacts[i] = [event]
            }
        }
        try collide(from: bodies, to: &advanced, contacts: &contacts)
        for (i, original) in advanced.enumerated() {
            var body = original
            var fragments: [Spawn]?
            for event in contacts[i] ?? [] {
                events.append(event)
                if fragments != nil { continue }
                for system in systems {
                    guard let result = try system.replacements(for: body.node, impact: event) else { continue }
                    // Damage can update appearance and metadata in place.
                    // Preserve support contact and sleep state across edits.
                    if result.count == 1, let same = result.first,
                        same.node.id == body.node.id, same.node.geometry == body.node.geometry,
                        same.node.subdivision == body.node.subdivision,
                        same.node.transform == body.node.transform,
                        same.node.component(RigidBody.type) == body.node.component(RigidBody.type),
                        same.node.component(ContactSphere.type) == body.node.component(ContactSphere.type),
                        same.velocity == body.velocity, same.angularVelocity == body.angularVelocity
                    {
                        body.node = same.node
                    } else {
                        fragments = result
                    }
                    break
                }
            }
            if let fragments {
                guard fragments.count <= 1024 else { throw SceneError.budgetExceeded }
                for spawn in fragments {
                    var result = try Body(spawn)
                    result.family = body.family ?? body.node.id
                    next.append(result)
                }
                replacements[body.node.id] = fragments.map(\.node)
            } else {
                next.append(body)
                replacements[body.node.id] = [body.node]
            }
        }
        var candidate = scene
        candidate.roots = scene.roots.flatMap { replacements[$0.id] ?? [$0] }
        // Activate at the boundary, ready to travel on the following step.
        // Keep the queue intact if validation fails (e.g. a duplicate fragment ID).
        if let due = scheduled[tick + 1] {
            candidate.roots.append(contentsOf: due.map(\.node))
            next.append(contentsOf: due)
            try candidate.validate()
            scheduled.removeValue(forKey: tick + 1)
        } else if !events.isEmpty {
            try candidate.validate()
        }
        scene = candidate
        bodies = next
        impacts = events
        tick += 1
    }
}
