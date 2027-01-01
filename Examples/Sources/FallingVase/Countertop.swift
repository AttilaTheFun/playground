import Destruction
import Foundation
import Physics
import ShakerGeometry
import ShakerMaterials
import ShakerScene

/// The presentation scene is editable like any other document. Keep the
/// collision surfaces at the root so their local coordinates are world metres.
public enum Countertop {
    public static func scene() -> Scene {
        let camera = Camera(eye: [1.95, 1.40, 3.35], target: [0.86, 0.69, -0.1], verticalFOV: 0.54)
        let plaster = Material("Lime plaster", [0.66, 0.44, 0.30], roughness: 0.92)
        let stone = Material("Travertine", [0.65, 0.57, 0.44], roughness: 0.55, pattern: .marble, frequency: 0.52)
        let bronze = Material("Bronze", [0.22, 0.091, 0.046], metallic: 0.85, roughness: 0.31)
        return Scene("The falling vase", camera: camera, background: [0.33, 0.42, 0.61]) {
            Node("floor", geometry: .box(size: [16, 0.1, 12]), material: stone).positioned([0, -0.05, 0])
                .collider()
            Node("counter", geometry: .box(size: [2.4, 0.08, 1.3], bevel: 0.012), material: .oak)
                .varnished().positioned([-0.70, 0.86, 0]).collider()
            Vase(height: 0.43, base: 0.08, neck: 0.049, bulge: 0.065, wall: 0.006, segments: 64)
                .positioned([0.32, 0.9, 0.12])
                .material(Material("Lagoon glaze", [0.019, 0.245, 0.253], roughness: 0.125, pattern: .ceramic))
                .physical(mass: 0.65, bounce: 0.14, friction: 0.38).destructible(energy: 0.61, pieces: 9)
            Node("cabinet", name: "Tambour cabinet") {
                Node("case", geometry: .box(size: [2.24, 0.75, 1.15], bevel: 0.014), material: .walnut).positioned(
                    [-0.7, 0.47, 0])
                Node("plinth", geometry: .box(size: [2.13, 0.1, 1.01]), material: bronze).positioned([
                    -0.7, 0.05, 0,
                ])
                Node("trim", geometry: .box(size: [2.30, 0.02, 1.19], bevel: 0.004), material: .brass).positioned([
                    -0.7, 0.85, 0,
                ])
                for i in 0..<48 {
                    Node(
                        "reed-\(i)", geometry: .box(size: [0.042, 0.736, 0.039], bevel: 0.009, steps: 1),
                        material: .walnut
                    )
                    .positioned([0.39 - Float(i) * 0.0465, 0.47, 0.58])
                }
                for i in 0..<2 {
                    Node("handle-\(i)", geometry: .cylinder(radius: 0.023, height: 0.035), material: .brass)
                        .rotated(.pi / 2, around: [1, 0, 0]).positioned([-0.62 - Float(i) * 0.16, 0.62, 0.62])
                }
            }
            Node("still-life", name: "Citrus bowl") {
                Node(
                    "bowl",
                    geometry: .lathe(profile: [
                        [0, 0], [0.095, 0], [0.098, 0.021], [0.163, 0.065],
                        [0.187, 0.098], [0.181, 0.099], [0.156, 0.074], [0.083, 0.033], [0, 0.033],
                    ]), material: .porcelain)
                for i in 0..<6 {
                    let angle = Float(i) * 2.39996
                    let r = Float(i) * 0.019
                    Node(
                        "orange-\(i)", geometry: .sphere(radius: 0.052),
                        material: Material("Orange", [0.9, 0.16 + Float(i) * 0.01, 0.008], roughness: 0.48)
                    )
                    .positioned([r * cos(angle), i == 0 ? 0.165 : 0.104, r * sin(angle)])
                }
            }.positioned([-0.31, 0.90, -0.065])
            Node("wall", geometry: .box(size: [14, 6, 0.1]), material: plaster).positioned([0, 2.95, -1.15])
            Node("skirting", geometry: .box(size: [14, 0.10, 0.035], bevel: 0.006), material: .walnut).positioned([
                0, 0.05, -1.09,
            ])
            Node("sun", light: Light(.sun, color: [1, 0.80, 0.59], intensity: 2.2, radius: 0.065))
                .rotated(0.77, around: [0, 0, 1]).rotated(0.48, around: [0, 1, 0])
            Node("window", light: Light(.point, color: [0.7, 0.87, 1], intensity: 4.5, radius: 0.5))
                .positioned([2.3, 2.5, 1.7])
        }
    }
    /// Track the fall, then ease into an elevated view of the fragments.
    public static func camera(tick: Int) -> Camera {
        func ease(_ start: Float, _ end: Float) -> Float {
            let t = min(1, max(0, (Float(tick) - start) / (end - start)))
            return t * t * (3 - 2 * t)
        }
        let pan = ease(-16, 90)
        let tilt = ease(17, 79)
        let settle = ease(65, 171)
        let target = Vector3(0.175 + 1.24 * pan + 0.32 * settle, 1.07 - 0.92 * tilt - 0.105 * settle, 0.04)
        let eye = Vector3(1.24 + 1.02 * pan, 1.58 + 0.31 * settle, 1.72 + 0.49 * pan - 0.53 * settle)
        return Camera(eye: eye, target: target, verticalFOV: 0.46 + 0.156 * pan)
    }

    public static func preview(impulse: Float = 1.25) throws -> PhysicsWorld {
        var world = try PhysicsWorld(scene(), systems: [FractureSystem()])
        try world.applyImpulse([impulse, 0, 0], to: "vase")
        return world
    }
}

/// Advance at the solver's fixed timestep, independent of display refresh.
/// Rewind and changes to the impulse both start a fresh simulation.
final class Fall {
    private var world: PhysicsWorld?
    private var impulse: Float?

    func scene(at time: Float, impulse: Float) throws -> Scene {
        let tick = Int((time / PhysicsWorld.timeStep).rounded())
        if self.impulse != impulse || (world?.tick ?? 0) > tick {
            world = try Countertop.preview(impulse: impulse)
            self.impulse = impulse
        }
        while let current = world?.tick, current < tick { try world?.step() }
        var scene = world?.scene ?? Countertop.scene()
        scene.camera = Countertop.camera(tick: tick)
        return scene
    }
}
