import ShakerGeometry
import ShakerScene

/// Initial velocity is authored on the prop. An impulse applied after
/// spawning changes the simulation while leaving the starting value intact.
public struct Launch: SystemModifier {
    public static let type = "Physics.Launch"
    @SceneInput("x", "Velocity X", -10_000...10_000, unit: "m/s") public var x: Float = 0
    @SceneInput("y", "Velocity Y", -10_000...10_000, unit: "m/s") public var y: Float = 0
    @SceneInput("z", "Velocity Z", -10_000...10_000, unit: "m/s") public var z: Float = 0
    @SceneInput("tick", "Launch tick", 0...72_000, unit: "", step: 1) public var tick: Float = 0
    public init(_ velocity: Vector3, atTick tick: Int = 0) {
        self.tick = Float(tick)
        x = velocity.x
        y = velocity.y
        z = velocity.z
    }
    // Preserve the original three-field wire format for immediate launches.
    public var component: Component { Component(Self.type, tick == 0 ? [$x, $y, $z] : [$x, $y, $z, $tick]) }

    /// Choose a whole number of fixed steps and solve the discrete gravity
    /// term exactly. The speed is a nominal range per second, before lift.
    public static func aimed(from origin: Vector3, at point: Vector3, speed: Float, gravity: Float = 9.81) throws
        -> Vector3
    {
        let delta = point - origin
        let dt = PhysicsWorld.timeStep
        guard delta.finite, delta.length > 0, speed.isFinite, speed > 0, gravity.isFinite, gravity >= 0,
            let steps = Int(exactly: (delta.length / speed / dt).rounded()), steps <= 72_000
        else { throw SceneError.invalidField("trajectory") }
        let time = Float(max(1, steps)) * dt
        var velocity = delta / time
        velocity.y += gravity * (time + dt) / 2
        guard velocity.finite, velocity.length <= 10_000 else { throw SceneError.invalidField("velocity") }
        return velocity
    }

    static func read(_ node: Node) throws -> (velocity: Vector3, tick: Int) {
        guard let value = node.component(Self.type) else { return (.zero, 0) }
        guard let x = value["x"], let y = value["y"], let z = value["z"],
            let tick = Int(exactly: value["tick"] ?? 0), (0...72_000).contains(tick),
            value == Launch([x, y, z], atTick: tick).component
                || (tick == 0
                    && value == Component(Self.type, Launch([x, y, z]).component.fields + [Launch(.zero).$tick]))
        else {
            throw SceneError.invalidComponent(Self.type)
        }
        return ([x, y, z], tick)
    }
}

extension Model {
    public func launched(velocity: Vector3, atTick tick: Int = 0) -> Node {
        system(Launch(velocity, atTick: tick))
    }
}
