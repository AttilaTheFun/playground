import Physics
import ShakerGeometry
import ShakerMaterials
import ShakerScene

/// A shot is an ordinary editable node. Keep the camera and aim out of
/// the simulation so moving the view after authoring never changes a take.
public enum Shot {
    public static func ball(
        in scene: Scene, from camera: Camera, at point: Vector3, tick: Int = 0,
        mass: Float = 0.04, speed: Float = 8
    ) throws -> Node {
        let distance = (point - camera.eye).length
        guard camera.isValid, point.finite, distance > 0.085, (0...72_000).contains(tick),
            (0.00001...1_000_000).contains(mass)
        else { throw SceneError.invalidField("shot") }
        let forward = (point - camera.eye).normalized()
        // Offset the ball to leave the target visible on the first frame.
        let depth = min(0.48, distance * 0.3)
        let start = camera.eye + depth * (forward + camera.right * 0.24 - camera.vertical * 0.14)
        let velocity = try Launch.aimed(from: start, at: point, speed: speed)
        let existing = Set(scene.roots.map(\.id))
        var i = 1
        while existing.contains("shot-\(i)") { i += 1 }
        return Node(
            "shot-\(i)", name: "Brass ball \(i)", geometry: .sphere(radius: 0.018, segments: 20, rings: 12),
            material: .brass
        )
        .positioned(start).physical(mass: mass, bounce: 0.32, friction: 0.15)
        .launched(velocity: velocity, atTick: tick)
    }
}
