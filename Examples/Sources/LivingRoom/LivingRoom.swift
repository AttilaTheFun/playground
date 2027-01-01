import Foundation
import Furniture
import ShakerGeometry
import ShakerMaterials
import ShakerScene

/// Original interior in metres. Subassemblies keep their own local origins,
/// so moving a table carries the books and ceramics along with it.
public enum LivingRoom {
    static let glaze = Material("Lagoon glaze", [0.019, 0.245, 0.253], roughness: 0.125, pattern: .ceramic)
    static let ink = Material("Ebony", [0.018, 0.015, 0.014], roughness: 0.45)
    static let plaster = Material("Limewash", [0.66, 0.563, 0.431], roughness: 0.91)
    static let clay = Material("Burnt sienna", [0.47, 0.093, 0.037], roughness: 0.84, pattern: .linen)
    static let pitch = Vector3(1, 0, 0)
    static let roll = Vector3(0, 0, 1)

    static func slab(_ id: String, _ size: Vector3, _ p: Vector3, _ material: Material, _ edge: Float = 0) -> Node
    {
        Node(id, geometry: .box(size: size, bevel: edge, steps: 2), material: material).positioned(p)
    }

    public static func scene() -> Scene {
        let camera = Camera(eye: [1.815, 1.52, 4.44], target: [0.133, 1.029, -0.913], verticalFOV: 0.625)
        return Scene("Sunday afternoon", camera: camera, background: [0.56, 0.73, 0.96]) {
            architecture
            skyline
            listeningCorner.positioned([2.305, 0, -1.808])
            palm("palm", ceramic: clay).scaled(0.916).positioned([1.34, 0, -1.33])
            palm("leaves", ceramic: .flax).scaled(1.35).positioned([-2.46, 0, -1.246])
            rug.positioned([0, 0, -0.33])
            Node("seating", name: "Conversation area") {
                sofa.positioned([-0.23, 0, -1.47])
                Chair().rotated(1.96).positioned([-1.765, 0, 0.091])
                table.rotated(-0.11).positioned([-0.058, 0.013, -0.192])
            }
            FloorLamp().positioned([-1.902, 0, -1.502])
            art.positioned([-0.23, 1.817, -2.055])
            Node("sun", light: Light(.sun, color: [1, 0.713, 0.427], intensity: 4.75, radius: 0.014))
                .rotated(1.073, around: roll).rotated(0.599)
            Node("skylight", light: Light(.point, color: [0.66, 0.83, 1], intensity: 12.8, radius: 0.86))
                .positioned([-2.74, 2.12, 0.26])
            Node("bounce", light: Light(.point, color: [1, 0.853, 0.74], intensity: 5.8, radius: 1.25))
                .positioned([2.4, 2.4, 1.75])
        }
    }

    static var sofa: Node {
        Node("lounge", name: "Spruce & saffron") {
            Sofa()
            Cushion(.turmeric).positioned([-0.796, 0.672, -0.014])
                .rotated(-0.35, around: pitch).rotated(-0.26, around: roll).rotated(0.207)
            Cushion(.flax).identified("linen").scaled(0.816).positioned([-0.514, 0.631, 0.129])
                .rotated(-0.32, around: pitch).rotated(0.165, around: roll).rotated(0.218)
            Cushion(clay).identified("accent").positioned([0.804, 0.654, 0.069])
                .rotated(-0.423, around: pitch).rotated(0.25, around: roll).rotated(-0.42)
        }
    }

    public static var table: Node {
        Node("table", name: "Coffee and books") {
            CoffeeTable()
            Node("atlas", name: "Atlas cover",
                 geometry: .box(size: [0.34, 0.049, 0.261], bevel: 0.003, steps: 2), material: clay)
                .positioned([-0.138, 0.3845, 0.078])
            Node("pages", name: "Atlas pages",
                 geometry: .box(size: [0.337, 0.036, 0.262], steps: 2), material: .flax)
                .positioned([-0.136, 0.385, 0.079])
            Node("sketchbook", name: "Sketchbook",
                 geometry: .box(size: [0.273, 0.029, 0.219], bevel: 0.003, steps: 2), material: .flax)
                .positioned([-0.169, 0.423, 0.064]).rotated(0.214)
            Node("espresso") {
                let cream = Material("Spun cream", [0.76, 0.62, 0.391], roughness: 0.24)
                Node(
                    "cup",
                    geometry: .lathe(profile: [
                        [0, 0], [0.038, 0], [0.042, 0.018], [0.049, 0.084], [0.048, 0.09], [0.045, 0.09],
                        [0.042, 0.069], [0, 0.067],
                    ]), material: cream)
                Node("drink", geometry: .cylinder(radius: 0.043, height: 0.002), material: ink).positioned([
                    0, 0.079, 0,
                ])
                Node(
                    "handle", geometry: .torus(radius: 0.022, tube: 0.005, segments: 28, sides: 8), material: cream
                )
                .rotated(.pi / 2, around: pitch).positioned([0.051, 0.054, 0])
                Node("saucer", geometry: .cylinder(radius: 0.085, height: 0.009), material: cream).positioned([
                    0, 0, 0,
                ])
            }.positioned([0.293, 0.365, 0.086])
            Vase(height: 0.17, base: 0.055, neck: 0.024, bulge: 0.047).material(glaze)
                .positioned([0.104, 0.36, -0.17])
            sprigs.positioned([0.104, 0.515, -0.17])
        }
    }

    static var architecture: Node {
        Node("room", name: "Oak and limewash") {
            slab("wall", [8, 3.8, 0.10], [0.25, 1.9, -2.15], plaster)
            slab("skirting", [8, 0.105, 0.03], [0.25, 0.0525, -2.085], .walnut, 0.004)
            slab("subfloor", [6.847, 0.055, 8], [0.51, -0.062, 1.5], ink)
            for i in 0..<32 {
                let z = Float(i) * 0.212 - 2.08
                let offset = sin(Float(i) * 2.6) * 0.86
                for j in -1...1 {
                    let x = Float(j) * 3.38 + offset
                    slab(
                        "board-" + String(i) + "-" + String(j), [3.378, 0.033, 0.211], [x, -0.0165, z], .oak, 0.001
                    ).varnished(amount: 0.56)
                }
            }
            Node("window", name: "West window") {
                slab("apron", [0.21, 0.29, 6], [0, 0.145, 0.73], plaster)
                slab("sill", [0.316, 0.054, 6], [0, 0.312, 0.73], .walnut)
                for i in 0..<7 {
                    slab("mullion-" + String(i), [0.125, 3.24, 0.052], [0, 1.82, Float(i) * 0.934 - 2.039], ink)
                }
                for i in 0..<3 {
                    slab("bar-" + String(i), [0.091, 0.034, 6], [0, 0.925 + Float(i) * 0.956, 0.75], ink)
                }
            }.positioned([-2.937, 0, 0])
        }
    }

    static var rug: Node {
        let flax = Material("Loop wool", [0.689, 0.537, 0.37], roughness: 0.98, pattern: .linen)
        let charcoal = Material("Charcoal wool", [0.046, 0.033, 0.027], roughness: 1)
        return Node("rug", name: "Flatwoven rug") {
            slab("wool", [3.19, 0.012, 1.937], [0, 0.006, 0], flax, 0.004)
            for i in 0..<7 {
                for j in 0..<3 {
                    let shade = (i + j) % 3 == 0 ? clay : charcoal
                    let loop: [Vector3] = [
                        [0, 0, -0.274], [0.192, 0, 0], [0, 0, 0.274], [-0.192, 0, 0], [0, 0, -0.274],
                    ]
                    Node("knot-" + String(i) + "-" + String(j)) {
                        Node("line", geometry: .tube(path: loop, radius: 0.007, sides: 6), material: shade)
                        slab("diamond", [0.064, 0.001, 0.064], [0, 0.0045, 0], shade).rotated(.pi / 4)
                    }.positioned([Float(i - 3) * 0.395, 0.008, Float(j - 1) * 0.566])
                }
            }
            for sign: Float in [-1, 1] {
                Node(sign < 0 ? "left" : "right") {
                    for i in 0..<5 {
                        let x = sign * (1.502 - Float(i) * 0.028)
                        slab(
                            "stripe-" + String(i), [i == 1 ? 0.021 : 0.009, 0.001, 1.932], [x, 0.0125, 0], charcoal
                        )
                    }
                    for i in 0..<57 {
                        let z = Float(i) * 0.0335 - 0.94
                        slab(
                            "fringe-" + String(i), [0.054 + 0.007 * sin(z * 22), 0.005, 0.015],
                            [1.619 * sign, 0.0025, z], flax)
                    }
                }
            }
        }
    }

    public static var art: Node {
        Node("print", name: "Solstice • screen print") {
            Node("frame", name: "Walnut frame",
                 geometry: .box(size: [1.668, 1.041, 0.066], bevel: 0.008, steps: 2), material: .walnut)
            Node("print", name: "Paper", geometry: .box(size: [1.624, 0.995, 0.012], steps: 2),
                 material: Material("Paper", [0.89, 0.76, 0.564]))
                .positioned([0, 0, 0.032])
            Node("sun", geometry: .cylinder(radius: 0.235, height: 0.003, segments: 80), material: clay)
                .rotated(1.5707963, around: [1, 0, 0]).positioned([0.26, 0.133, 0.04])
            for i in 0..<13 {
                slab(
                    "cloud-" + String(i), [0.39 + 0.04 * cos(Float(i) * 0.62), 0.004, 0.001],
                    [-0.433, 0.223 + Float(i) * 0.014, 0.04], .walnut)
            }
            for i in 0..<3 {
                let palette = [Material.turmeric, Material.spruce, ink]
                let ridge = (0...36).map { j -> Point2 in
                    let x = Float(18 - j) * 0.04
                    let y = 0.107 * cos(4.9 * x + Float(i) * 1.96) - Float(i) * 0.127
                    return [x, y]
                }
                Node(
                    "ridge-" + String(i),
                    geometry: .extrude(contour: [[-0.72, -0.416], [0.72, -0.416]] + ridge, depth: 0.001),
                    material: palette[i]
                )
                .positioned([0, 0, 0.044 + Float(i) * 0.003])
            }
        }
    }
}
