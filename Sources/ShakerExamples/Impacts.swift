import Destruction
import Physics
import ShakerGeometry
import ShakerMaterials
import ShakerScene

public enum Impacts {
    public static func scene() -> Scene {
        let porcelain = Material("Celadon", [0.313, 0.66, 0.618], roughness: 0.19, pattern: .ceramic)
        let basalt = Material("Volcanic stone", [0.028, 0.036, 0.054], roughness: 0.67)
        let camera = Camera(eye: [-0.888, 0.448, 0.907], target: [0, 0.205, 0.06], verticalFOV: 0.515)
        return Scene("Three strikes", camera: camera, background: [0.105, 0.15, 0.246]) {
            Node("floor", name: "Stone platform", geometry: .box(size: [10, 0.12, 10]), material: basalt)
                .positioned([0, -0.06, 0]).collider()
            Vase(segments: 64).named("Celadon vase").material(porcelain)
                .physical(mass: 4, bounce: 0.1, friction: 0.74).destructible(health: 52, pieces: 9)
            for i in 0..<3 {
                let time = Float(i + 1) * 0.19
                // Semi-implicit Euler reaches the initial height after
                // n steps when v0 = g * (n + 1) * dt / 2.
                let lift = 9.81 * (time + PhysicsWorld.timeStep) / 2
                let x = Float(i - 1) * 0.048
                Node("ball-\(i+1)", name: "Brass ball \(i+1)", geometry: .sphere(radius: 0.018), material: .brass)
                    .positioned([x, 0.193, 0.129 + time * 2])
                    .physical(mass: 0.12, bounce: 0.24, friction: 0.13).launched(velocity: [0, lift, -2])
            }
            Node("key", light: Light(.point, color: [1, 0.881, 0.705], intensity: 2.3, radius: 0.129)).positioned([
                -0.56, 1.12, 0.351,
            ])
            Node("rim", light: Light(.point, color: [0.618, 0.807, 1], intensity: 2.2, radius: 0.16)).positioned([
                0.471, 0.67, -0.424,
            ])
            Node("fill", light: Light(.point, color: [1, 0.598, 0.295], intensity: 0.62, radius: 0.17)).positioned(
                [0.69, 0.25, 0.544])
        }
    }
}
