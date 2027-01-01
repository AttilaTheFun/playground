import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

extension PocketWatch {
    static let gold = Material("Champagne gold", [0.96, 0.62, 0.24], metallic: 0.94, roughness: 0.225)
    static let rose = Material("Rose gold", [0.89, 0.37, 0.184], metallic: 0.94, roughness: 0.243)
    static let blue = Material("Blued steel", [0.012, 0.058, 0.157], metallic: 0.78, roughness: 0.25)
    static let onyx = Material("Obsidian", [0.008, 0.011, 0.02], metallic: 0.32, roughness: 0.29)

    /// Local coordinates are millimetres. Rotate the cylinders and rings a
    /// quarter turn about X to face the viewer along the watch's Z axis.
    public static var housing: Node {
        Node("case", name: "Guilloché case") {
            Node("back", name: "Gold back", geometry: .cylinder(radius: 24.8, height: 2.05, segments: 160),
                 material: gold)
                .rotated(1.5707963, around: [1, 0, 0]).positioned([0, 0, -2.975])
            Node("plate", name: "Obsidian plate", geometry: .cylinder(radius: 23.8, height: 0.54, segments: 160),
                 material: onyx)
                .rotated(1.5707963, around: [1, 0, 0]).positioned([0, 0, -1.69])
            band("middle", 22.85, 25.85, 4.1, -1.29, rose)
            Node("lower", name: "Lower rim",
                 geometry: .torus(radius: 24.93, tube: 1.12, segments: 160, sides: 10), material: gold)
                .rotated(1.5707963, around: [1, 0, 0]).positioned([0, 0, -2.72])
            Node("upper", name: "Upper rim",
                 geometry: .torus(radius: 24.86, tube: 1.34, segments: 160, sides: 10), material: gold)
                .rotated(1.5707963, around: [1, 0, 0]).positioned([0, 0, 0.72])
            Node("bezel", name: "Rose gold bezel",
                 geometry: .torus(radius: 23.74, tube: 0.425, segments: 160, sides: 10), material: rose)
                .rotated(1.5707963, around: [1, 0, 0]).positioned([0, 0, 1.77])
            Node("bead", name: "Bead",
                 geometry: .torus(radius: 24.18, tube: 0.176, segments: 160, sides: 10), material: gold)
                .rotated(1.5707963, around: [1, 0, 0]).positioned([0, 0, 1.929])
            Node("black", name: "Black inlay",
                 geometry: .torus(radius: 25.85, tube: 0.23, segments: 160, sides: 10), material: onyx)
                .rotated(1.5707963, around: [1, 0, 0]).positioned([0, 0, -0.197])
            Node("edge", name: "Gold edge",
                 geometry: .torus(radius: 25.85, tube: 0.23, segments: 160, sides: 10), material: gold)
                .rotated(1.5707963, around: [1, 0, 0]).positioned([0, 0, -2.106])
            Node("flutes", name: "Coin edge") {
                for i in 0..<180 {
                    let a = tau * Float(i) / 180
                    bar("rib-\(i)", [0.43, 0.36, 1.62], polar(25.84, a, -1.15), gold, 0.083)
                        .rotated(a, around: axle)
                }
            }
            for i in 0..<7 {
                wire("turn-\(i)", 15.02 + Float(i) * 0.22, 0.054, -1.42, blue)
            }
            for i in 0..<12 {
                let a = tau * Float(i) / 12
                screw("bolt-\(i)", 0.41, angle: a * 1.4).positioned(polar(15.81, a, -1.36))
            }
        }
    }
    static func screw(_ id: String, _ r: Float, angle: Float) -> Node {
        Node(id) {
            disk("head", r, 0.18, 0, blue)
            wire("edge", r * 0.94, r * 0.085, 0.063, silver)
            bar("slot", [1.76 * r, 0.24 * r, 0.024], [0, 0, 0.092], onyx)
        }.rotated(angle, around: axle)
    }
    public static var crown: Node {
        Node("crown", name: "Fluted crown & bow") {
            Node(
                "stem",
                geometry: .lathe(
                    profile: [
                        [0, 24.3], [3.75, 24.3], [3.7, 26.05], [2.45, 26.86], [2.12, 28.52], [1.35, 29.9],
                        [0, 29.9],
                    ], smooth: false), material: gold)
            Node("collar", geometry: .torus(radius: 2.31, tube: 0.24), material: rose).positioned([0, 27.2, 0])
            Node(
                "knob",
                geometry: .lathe(profile: [
                    [0, 28.25], [2.2, 28.25], [3.1, 28.67], [3.29, 29.86], [3, 30.81], [1.86, 31.34], [0, 31.34],
                ]), material: gold)
            for i in 0..<36 {
                let a = tau * Float(i) / 36
                bar("knurl-\(i)", [0.455, 1.73, 0.246], [3.065 * cos(a), 29.74, -3.065 * sin(a)], gold, 0.112)
                    .rotated(a)
            }
            Node("cap", geometry: .sphere(radius: 1.62), material: blue).scaled([1, 0.277, 1]).positioned([
                0, 31.24, 0,
            ])
            Node("bow", name: "Bow", geometry: .torus(radius: 6.03, tube: 0.88, segments: 72, sides: 10),
                 material: gold)
                .rotated(1.5707963, around: [1, 0, 0]).positioned([0, 33.36, 0])
            Node("fillet", name: "Fillet", geometry: .torus(radius: 6.03, tube: 0.145, segments: 72, sides: 10),
                 material: rose)
                .rotated(1.5707963, around: [1, 0, 0]).positioned([0, 33.36, 0.859])
        }
    }
    static var chain: Node {
        // Place links at approximately equal arc length. Rotate alternate
        // links around the local tangent so the chain reads from either side.
        let stops: [Vector3] = [
            [5.8, 35.54, 0], [15, 34.9, -1.38], [29, 27.4, -2.55], [37, 16.8, -2.55], [39, 1, -2.55],
            [36, -13, -2.55], [36, -29, -2.55], [42, -39, -2.55], [59, -43, -2.55], [69, -40, -2.55],
            [74, -29, -2.55], [68, -20, -2.55], [55, -24, -2.55], [44, -42, -2.55], [44, -68, -2.55],
        ]
        var links: [Node] = []
        if let points = try? Mesh.spline(stops, steps: 48) {
            var center = points[0]
            for point in points {
                let delta = point - center
                if delta.length < 2.142 { continue }
                let twist: Float = links.count.isMultiple(of: 2) ? 1.158 : -0.417
                let link = Node(
                    "link-\(links.count)", geometry: .torus(radius: 1.04, tube: 0.318, segments: 24, sides: 8),
                    material: gold
                )
                .scaled([1.459, 1, 1])
                .rotated(.pi / 2 + twist, around: pitch)
                .rotated(atan2(delta.y, delta.x), around: axle).positioned(center)
                links.append(link)
                center += delta.normalized() * 2.142
            }
        }
        return Node("chain", name: "Fob chain") { links }
    }
}
