import Foundation
import ShakerAnimation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

/// A skeleton pocket watch. Local dimensions inside the watch are in mm.
/// The parent converts to scene metres exactly once.
public enum PocketWatch {
    static let tau = Float.pi * 2
    static let axle = Vector3(0, 0, 1)
    static let pitch = Vector3(1, 0, 0)
    static let gold = Material("Champagne gold", [0.96, 0.62, 0.24], metallic: 0.94, roughness: 0.225)
    static let rose = Material("Rose gold", [0.89, 0.37, 0.184], metallic: 0.94, roughness: 0.243)
    static let silver = Material("Rhodium", [0.812, 0.858, 0.905], metallic: 0.96, roughness: 0.24)
    static let blue = Material("Blued steel", [0.012, 0.058, 0.157], metallic: 0.78, roughness: 0.25)
    static let onyx = Material("Obsidian", [0.008, 0.011, 0.02], metallic: 0.32, roughness: 0.29)
    static let ruby = Material(
        "Ruby jewel", [0.572, 0.003, 0.047], metallic: 0.48, roughness: 0.16, emission: [0.07, 0, 0.006])
    static let enamel = Material("Ivory enamel", [0.898, 0.854, 0.733], roughness: 0.305)
    static let vermilion = Material("Vermilion", [0.83, 0.045, 0.012], metallic: 0.29, roughness: 0.29)
    static let bed = Material(
        "Midnight suede", [0.012, 0.031, 0.052], roughness: 0.91, pattern: .leather, frequency: 0.09)

    public static let camera = Camera(
        eye: [0.027, -0.049, 0.115], target: [0.003, 0.0034, 0], verticalFOV: 0.527)

    /// A continuous camera move. Keep the angle of view constant so a
    /// glTF player can follow the same shot with a perspective camera.
    public static func film() -> Clip {
        var result = clip()
        result.name = "Meridian"
        func shot(_ time: Float, _ eye: Vector3, _ target: Vector3, _ lens: Float) -> CameraKey {
            CameraKey(
                time,
                Camera(
                    eye: eye * 0.001, target: target * 0.001, verticalFOV: camera.verticalFOV,
                    apertureRadius: lens * 0.001))
        }
        result.camera = CameraTrack([
            CameraKey(0, camera),
            shot(4, [-13.8, -22.1, 17.6], [-4.31, -7.06, 0.72], 0.42),
            shot(8, [16.24, -7.35, 25.82], [5.511, -0.45, 0.777], 0.56),
            shot(12, [32.1, -35.7, 122.8], [0.8, 4.2, 0], 1.117),
        ])
        return result
    }

    public static func scene() -> Scene {
        return Scene("Meridian", camera: camera, background: [0.43, 0.48, 0.62]) {
            Node("watch", name: "Meridian  ·  No. 1") {
                housing
                dial
                movement
                hands
                crown
                chain
            }.rotated(0.259, around: axle).scaled(0.001)
            Node("leather", name: "Midnight suede", geometry: .box(size: [285, 240, 4]), material: bed).scaled(
                0.001
            ).positioned([0, 0, -0.006])
            Node("softbox", light: Light(.point, color: [1, 0.857, 0.712], intensity: 0.0126, radius: 0.02))
                .positioned([-0.052, 0.036, 0.049])
            Node("rim", light: Light(.point, color: [0.59, 0.764, 1], intensity: 0.009, radius: 0.016)).positioned(
                [0.033, 0.031, 0.024])
            Node("strip", light: Light(.point, color: [1, 0.664, 0.376], intensity: 0.0068, radius: 0.013))
                .positioned([0.015, -0.056, 0.013])
        }
    }
    static func disk(_ id: String, _ r: Float, _ depth: Float, _ z: Float, _ m: Material) -> Node {
        let n = r > 12 ? 160 : r > 2 ? 72 : 32
        return Node(id, geometry: .cylinder(radius: r, height: depth, segments: n), material: m).rotated(
            .pi / 2, around: pitch
        ).positioned([0, 0, z])
    }
    static func wire(_ id: String, _ r: Float, _ t: Float, _ z: Float, _ m: Material) -> Node {
        let n = r > 12 ? 160 : r > 2 ? 72 : 32
        return Node(id, geometry: .torus(radius: r, tube: t, segments: n, sides: 10), material: m).rotated(
            .pi / 2, around: pitch
        ).positioned([0, 0, z])
    }
    static func band(_ id: String, _ inner: Float, _ outer: Float, _ depth: Float, _ z: Float, _ m: Material)
        -> Node
    {
        let h = depth / 2
        let section: [Point2] = [[inner, -h], [outer, -h], [outer, h], [inner, h], [inner, -h]]
        return Node(
            id, geometry: .lathe(profile: section, segments: outer > 12 ? 160 : 64, smooth: false), material: m
        )
        .rotated(.pi / 2, around: pitch).positioned([0, 0, z])
    }
    static func bar(_ id: String, _ size: Vector3, _ p: Vector3, _ m: Material, _ bevel: Float = 0) -> Node {
        Node(id, geometry: .box(size: size, bevel: bevel, steps: 2), material: m).positioned(p)
    }
    static func polar(_ r: Float, _ a: Float, _ z: Float) -> Vector3 {
        [r * cos(a), r * sin(a), z]
    }
    static func prism(_ id: String, _ points: [Point2], _ depth: Float, _ z: Float, _ m: Material) -> Node {
        Node(id, geometry: .extrude(contour: points, depth: depth), material: m).positioned([0, 0, z])
    }
}
