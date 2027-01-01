import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

// All distances are in metres. The vessels are set dressing, with no physics.
func makeScene(_ inputs: SceneInputs) -> Scene {
    @SceneInput("height", "Bottle", 0.4...0.73, in: inputs) var height: Float = 0.56
    @SceneInput("glaze", "Glaze", 0...1, unit: "", in: inputs) var glaze: Float = 0.68
    @SceneInput("moon", "Eclipse", -0.65...0.65, in: inputs) var moon: Float = -0.285
    @SceneInput("light", "Halo", 0...4, unit: "", in: inputs) var light: Float = 1.08

    let ink = Material("Basalt", [0.013, 0.022, 0.029], roughness: 0.28, pattern: .marble)
    let wall = Material("Midnight", [0.018, 0.031, 0.047], roughness: 0.89)
    let jade = Material("Celadon", [0.016, 0.23, 0.22], roughness: 0.62, pattern: .ceramic)
    let red = Material("Oxblood", [0.45, 0.048, 0.022], roughness: 0.45, pattern: .ceramic)
    let chalk = Material("Bone", [0.87, 0.73, 0.50], roughness: 0.46, pattern: .ceramic)
    let gold = Material("Moon", [0.23, 0.08, 0.03], emission: [1, 0.24, 0.035] * light)

    func foot(_ id: String, radius: Float, lift: Float) -> Node {
        Node(id) {
            Node("stone", geometry: .cylinder(radius: radius, height: lift, segments: 96), material: ink)
                .positioned([0, lift * 0.5, 0])
            Node("inlay", geometry: .torus(radius: radius, tube: 0.0018, segments: 96), material: .brass)
                .positioned([0, lift - 0.008, 0])
        }
    }
    let camera = Camera(eye: [0.25, 0.61, 2.25], target: [0, 0.367, 0], verticalFOV: 0.46)
    return Scene("Eclipse", camera: camera, background: [0.018, 0.024, 0.033]) {
        Node("table", geometry: .box(size: [6, 0.1, 5]), material: ink).positioned([0, -0.05, 0])
        Node("wall", geometry: .box(size: [6, 3, 0.1]), material: wall).positioned([0, 1, -0.83])
        for i in 0..<28 {
            Node("reed-\(i)", geometry: .cylinder(radius: 0.016, height: 2.2), material: ink)
                .positioned([0.4 + Float(i) * 0.034, 1.1, -0.755])
        }
        Node("sunset", geometry: .cylinder(radius: 0.398, height: 0.012, segments: 144), material: gold)
            .rotated(.pi / 2, around: [1, 0, 0]).positioned([moon, 0.46, -0.72])
        Node("orbit", geometry: .torus(radius: 0.428, tube: 0.004, segments: 144), material: .brass)
            .rotated(.pi / 2, around: [1, 0, 0]).positioned([moon, 0.46, -0.70])

        Node("flask") {
            foot("foot", radius: 0.191, lift: 0.116)
            Vase(height: height, base: 0.093, neck: 0.03, bulge: 0.079, segments: 96)
                .material(jade).varnished(amount: glaze).positioned([0, 0.116, 0])
            Node("rim", geometry: .torus(radius: 0.03, tube: 0.0028), material: .brass)
                .positioned([0, 0.116 + height, 0])
            for i in 0..<3 {
                let t = Float(0.78) + Float(i) * 0.018
                let r = Vase.radiusV1(t, 0.093, 0.03, 0.079)
                Node(
                    "band-\(i)", geometry: .torus(radius: r, tube: i == 1 ? 0.003 : 0.001, segments: 96),
                    material: .brass
                ).positioned([0, 0.116 + t * height, 0])
            }
        }.positioned([-0.08, 0, -0.09])
        Node("jar") {
            foot("foot", radius: 0.224, lift: 0.041)
            let profile: [Point2] = [
                [0, 0], [0.108, 0], [0.112, 0.012], [0.142, 0.021], [0.164, 0.045],
                [0.181, 0.076], [0.187, 0.109], [0.185, 0.137], [0.173, 0.159],
                [0.142, 0.181], [0.089, 0.197], [0.068, 0.211], [0.062, 0.228],
                [0.062, 0.265], [0.069, 0.271], [0.069, 0.276], [0.054, 0.276],
                [0.054, 0.22], [0.072, 0.192], [0.145, 0.162], [0.173, 0.12],
                [0.163, 0.07], [0.12, 0.02], [0, 0.02],
            ]
            Node("stoneware", geometry: .lathe(profile: profile, segments: 96), material: red)
                .varnished(amount: glaze).positioned([0, 0.041, 0])
            Node("band", geometry: .torus(radius: 0.062, tube: 0.003), material: .brass)
                .positioned([0, 0.30, 0])
        }.positioned([-0.393, 0, 0.21])
        Node("bowl") {
            foot("foot", radius: 0.244, lift: 0.078)
            Vase(height: 0.186, base: 0.094, neck: 0.214, bulge: 0.02, segments: 96)
                .material(chalk).varnished(amount: glaze).positioned([0, 0.078, 0])
            Node("lip", geometry: .torus(radius: 0.214, tube: 0.002, segments: 96), material: .brass)
                .positioned([0, 0.264, 0])
        }.positioned([0.327, 0, 0.083])

        Node("key", light: Light(.point, color: [1, 0.9, 0.77], intensity: 3.8, radius: 0.32))
            .positioned([-1.2, 1.42, 1.05])
        Node("edge", light: Light(.point, color: [0.48, 0.74, 1], intensity: 2.4, radius: 0.18))
            .positioned([1.08, 0.99, -0.18])
    }
}
