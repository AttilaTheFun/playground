import Foundation
import Furniture
import ShakerGeometry
import ShakerMaterials
import ShakerScene

extension LivingRoom {
    static var listeningCorner: Node {
        let oak = Material.walnut.applying(.varnish, amount: 0.53)
        return Node("console", name: "Listening corner") {
            for i in 0..<4 {
                let x: Float = i % 2 == 0 ? -0.644 : 0.644
                let z: Float = i < 2 ? -0.173 : 0.173
                Node(
                    "foot-" + String(i), geometry: .cylinder(radius: 0.022, height: 0.196, segments: 16),
                    material: .brass
                )
                .positioned([x, 0.098, z])
            }
            slab("back", [1.49, 0.507, 0.037], [0, 0.451, -0.222], ink)
            slab("top", [1.528, 0.043, 0.524], [0, 0.711, 0], oak, 0.007)
            slab("bottom", [1.528, 0.039, 0.517], [0, 0.204, 0], oak, 0.007)
            for i in 0..<3 {
                let x = Float(i - 1) * 0.728
                slab("upright-" + String(i), [0.047, 0.48, 0.511], [x, 0.457, 0], oak, 0.004)
            }
            slab("drawer", [0.662, 0.448, 0.024], [0.362, 0.457, 0.236], .walnut)
            for j in 0..<21 {
                slab(
                    "flute-" + String(j), [0.023, 0.448, 0.024], [0.049 + 0.0313 * Float(j), 0.457, 0.253], oak,
                    0.006)
            }
            slab("pull", [0.16, 0.013, 0.033], [0.358, 0.551, 0.273], .brass, 0.004)
            collection.positioned([-0.67, 0.224, 0.013])
            speaker.positioned([-0.52, 0.733, -0.04])
            turntable.positioned([0.063, 0.733, 0.039])
            speaker.identified("right").positioned([0.562, 0.733, -0.04])
            sleeve.positioned([-0.135, 1.584, -0.247]).scaled(1.34)
        }
    }

    private static var collection: Node {
        let palette: [Material] = [.flax, clay, ink, .spruce, .turmeric, ink, .flax]
        return Node("albums", name: "Sleeves") {
            for i in 0..<30 {
                let x = Float(i) * 0.0174
                let h = 0.335 + 0.013 * sin(Float(i) * 2)
                let z = 0.019 * cos(Float(i))
                let color = palette[(i * 3 + i / 5) % palette.count]
                Node("lp-" + String(i)) {
                    slab("sleeve", [0.016, h, 0.349], [0, h * 0.5, 0], color, 0.002)
                    slab("mark", [0.008, 0.047, 0.002], [0, 0.264, 0.175], i % 3 == 0 ? ink : .brass)
                }.rotated(i < 21 ? 0 : -0.24, around: roll).positioned([x, 0, z])
            }
        }
    }

    private static var speaker: Node {
        Node("speaker", name: "Bookshelf speaker") {
            slab("case", [0.23, 0.414, 0.237], [0, 0.207, 0], .walnut, 0.008)
            slab("baffle", [0.197, 0.387, 0.014], [0, 0.207, 0.118], ink, 0.004)
            for i in 0...1 {
                let r: Float = i == 0 ? 0.085 : 0.046
                Node(i == 0 ? "woofer" : "tweeter") {
                    Node(
                        "cone",
                        geometry: .lathe(
                            profile: [
                                [0, 0], [r, 0], [r, 0.017], [r * 0.85, 0.021], [r * 0.41, 0.01], [0, 0.011],
                            ], segments: 32), material: Material("Graphite", [0.044, 0.052, 0.055]))
                    Node(
                        "bezel", geometry: .torus(radius: r, tube: 0.003, segments: 32, sides: 6), material: .brass
                    ).positioned([0, 0.018, 0])
                    Node(
                        "cap", geometry: .sphere(radius: 0.022, segments: 16, rings: 8),
                        material: i == 0 ? ink : .brass
                    )
                    .scaled([1, 0.56, 1]).positioned([0, 0.011, 0])
                }.rotated(.pi / 2, around: pitch).positioned([0, i == 0 ? 0.141 : 0.313, 0.125])
            }
        }
    }

    private static var turntable: Node {
        Node("deck", name: "Turntable") {
            slab("plinth", [0.483, 0.069, 0.356], [0, 0.0345, 0], ink, 0.009)
            Node("platter", geometry: .cylinder(radius: 0.151, height: 0.029), material: .steel).positioned([
                -0.045, 0.083, 0,
            ])
            Node("vinyl", geometry: .cylinder(radius: 0.155, height: 0.004), material: ink).positioned([
                -0.045, 0.099, 0,
            ])
            Node("label", geometry: .cylinder(radius: 0.052, height: 0.002), material: clay).positioned([
                -0.045, 0.102, 0,
            ])
            Node(
                "arm",
                geometry: .tube(
                    path: [
                        [0.185, 0.069, -0.094], [0.185, 0.129, -0.094], [0.129, 0.122, 0.07],
                        [0.067, 0.114, 0.084],
                    ], radius: 0.006), material: .steel)
            slab("stylus", [0.026, 0.014, 0.012], [0.069, 0.109, 0.085], .turmeric)
            for i in 0..<3 {
                Node(
                    "dial-" + String(i), geometry: .cylinder(radius: 0.013, height: 0.016, segments: 16),
                    material: .brass
                )
                .rotated(.pi / 2, around: pitch).positioned([0.112 + Float(i) * 0.046, 0.039, 0.183])
            }
        }
    }
    private static var sleeve: Node {
        Node("sleeve", name: "Gold pressing") {
            slab("frame", [0.43, 0.43, 0.025], [0, 0, 0], ink, 0.004)
            slab("mat", [0.408, 0.408, 0.009], [0, 0, 0.013], .flax)
            Node("disc", geometry: .cylinder(radius: 0.147, height: 0.005), material: ink)
                .rotated(.pi / 2, around: pitch).positioned([0, 0.01, 0.021])
            Node("label", geometry: .cylinder(radius: 0.045, height: 0.003), material: .turmeric)
                .rotated(.pi / 2, around: pitch).positioned([0, 0.01, 0.025])
            slab("plaque", [0.092, 0.015, 0.005], [0, -0.171, 0.021], .brass)
        }
    }
}
