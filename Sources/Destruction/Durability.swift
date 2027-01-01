import Foundation
import Physics
import ShakerGeometry
import ShakerMaterials
import ShakerScene

/// Cumulative alternative to a single-impact energy threshold. Both
/// modes occupy the same system slot so the last modifier wins.
public struct Durability: SystemModifier {
    public static let pointsPerJoule: Float = 100
    @SceneInput("health", "Health", 0.001...100_000_000, unit: "pt") public var health: Float = 100
    @SceneInput("damage", "Damage", 0...100_000_000, unit: "pt") public private(set) var damage: Float = 0
    @SceneInput("pieces", "Slices per band", 3...32, unit: "", step: 1) public var pieces: Float = 7
    public var remaining: Float { max(0, health - damage) }
    public init(health: Float, pieces: Int = 7) {
        self.health = health
        self.pieces = Float(pieces)
    }
    init(health: Float, pieces: Int, damage: Float) {
        self.init(health: health, pieces: pieces)
        self.damage = damage
    }
    public init?(node: Node) {
        guard let record = node.component(Brittle.type), let h = record["health"], let d = record["damage"],
            let count = record["pieces"], let n = Int(exactly: count), d < h
        else { return nil }
        self.init(health: h, pieces: n, damage: d)
        guard component == record, record.fields.allSatisfy({ $0.accepts($0.value) }) else { return nil }
    }
    public var component: Component { Component(Brittle.type, [$health, $damage, $pieces]) }
}

extension Model {
    public func destructible(health: Float, pieces: Int = 7) -> Node {
        system(Durability(health: health, pieces: pieces))
    }
}

extension FractureSystem {
    /// Add visible fissures where significant impacts land. Trace the
    /// tessellated outer profile so a custom live shape keeps its cracks.
    static func crack(_ node: inout Node, vase: Vase, at point: Vector3, before: Float, after: Float) throws {
        let previous = Int(before * 8)
        let stage = Int(after * 8)
        guard stage > previous else { return }
        let profile = try vase.resolvedProfile()
        let rings = (profile.count - 4) / 2
        let sector = 2 * Float.pi / vase.segments
        let local = node.transform.localPoint(point)
        let angle = atan2(local.z, local.x)
        let ink = Material("Ceramic fissure", [0.016, 0.008, 0.004], roughness: 0.95)
        let h = vase.height
        func surface(_ a: Float, _ y: Float) -> Vector3 {
            let t = Float(rings) * min(0.996, max(0.004, y / h))
            let lower = Int(t)
            let f = t - Float(lower)
            let r = profile[1 + lower].x * (1 - f) + profile[2 + lower].x * f
            let delta = a - (a / sector).rounded(.down) * sector - sector * 0.5
            let radius = r * cos(sector * 0.5) / cos(delta)
            return [radius * cos(a), h * (t / Float(rings)), radius * sin(a)]
        }
        let base = min(0.94 * h, max(0.06 * h, local.y))
        for level in (previous + 1)...stage {
            let phase = Float(level) * 2.39996
            let slope: Float = base > h * 0.66 ? -1 : base < h * 0.34 ? 1 : (level.isMultiple(of: 2) ? -1 : 1)
            let reach = h * (0.123 + 0.019 * Float(level))
            let width = 0.42 * sin(phase)
            var path: [Vector3] = []
            for i in 0...20 {
                let f = Float(i) / 20
                let jag = 0.036 * sin(Float(i) * 2.24 + phase) * min(1, f * 10)
                path.append(surface(angle + width * f + jag, base + slope * reach * f))
            }
            var id = "fissure-" + String(level)
            while node.children.contains(where: { $0.id == id }) { id += "-" }
            let radius = min(h * 0.0025, vase.wall * 0.21) * (0.47 + 0.115 * Float(level))
            let line = Node(
                id, name: "Crack " + String(level), geometry: .tube(path: path, radius: radius, sides: 5),
                material: ink)
            _ = try line.mesh()
            node.children.append(line)
        }
    }
}
