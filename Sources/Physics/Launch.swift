import ShakerGeometry
import ShakerScene

/// Initial velocity is authored on the prop. An impulse applied after
/// spawning changes the simulation while leaving the starting value intact.
public struct Launch: SystemModifier {
    public static let type = "Physics.Launch"
    @Editable("x", "Velocity X", -10_000...10_000, unit: "m/s") public var x: Float = 0
    @Editable("y", "Velocity Y", -10_000...10_000, unit: "m/s") public var y: Float = 0
    @Editable("z", "Velocity Z", -10_000...10_000, unit: "m/s") public var z: Float = 0
    public init(_ velocity: Vector3) {
        x = velocity.x
        y = velocity.y
        z = velocity.z
    }
    public var component: Component { Component(Self.type, [$x, $y, $z]) }

    static func velocity(_ node: Node) throws -> Vector3 {
        guard let value = node.component(Self.type) else { return .zero }
        guard let x = value["x"], let y = value["y"], let z = value["z"], Launch([x, y, z]).component == value
        else {
            throw SceneError.invalidComponent(Self.type)
        }
        return [x, y, z]
    }
}

extension Model {
    public func launched(velocity: Vector3) -> Node { system(Launch(velocity)) }
}
