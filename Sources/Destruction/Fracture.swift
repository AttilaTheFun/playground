import Foundation
import Physics
import ShakerGeometry
import ShakerScene

public struct Brittle: SystemModifier {
    public static let type = "Destruction.Brittle"
    @SceneInput("energy", "Breaking energy", 0.0001...1_000_000, unit: "J") public var energy: Float = 0.8
    @SceneInput("pieces", "Slices per band", 3...32, unit: "", step: 1) public var pieces: Float = 7

    public init(energy: Float = 0.8, pieces: Int = 7) {
        self.energy = energy
        self.pieces = Float(pieces)
    }
    public var component: Component { Component(Self.type, [$energy, $pieces]) }
}

extension Model {
    public func destructible(energy: Float = 0.8, pieces: Int = 7) -> Node {
        system(Brittle(energy: energy, pieces: pieces))
    }
}

/// Split a lathed vessel into sealed pieces at an impact. Stagger the seams
/// between bands. Every cut follows the original tessellation.
public struct FractureSystem: ImpactSystem {
    public init() {}

    public func replacements(for node: Node, impact: Impact) throws -> [Spawn]? {
        guard let brittle = node.component(Brittle.type) else { return nil }
        guard let value = brittle["pieces"], let requested = Int(exactly: value), (3...32).contains(requested)
        else {
            throw SceneError.invalidComponent(Brittle.type)
        }
        guard case .vase(let vase) = node.geometry else { return nil }
        let threshold: Float
        if let health = brittle["health"] {
            guard let damage = brittle["damage"], health > 0, damage >= 0, damage < health,
                brittle == Durability(health: health, pieces: requested, damage: damage).component
            else {
                throw SceneError.invalidComponent(Brittle.type)
            }
            threshold = (health - damage) / Durability.pointsPerJoule
            if impact.energy < threshold {
                let loss = damage + impact.energy * Durability.pointsPerJoule
                if loss < health {
                    var updated = node
                    updated.install(Durability(health: health, pieces: requested, damage: loss).component)
                    try Self.crack(
                        &updated, vase: vase, at: impact.point, before: damage / health, after: loss / health)
                    return [Spawn(updated, velocity: impact.velocity, angularVelocity: impact.angularVelocity)]
                }
            }
        } else {
            guard let energy = brittle["energy"], energy > 0,
                brittle == Brittle(energy: energy, pieces: requested).component
            else {
                throw SceneError.invalidComponent(Brittle.type)
            }
            threshold = energy
            guard impact.energy >= threshold else { return nil }
        }
        let shards = try Self.fragments(vase, pieces: requested)
        var parts: [(Geometry, Vector3, Float)] = []
        var volume: Float = 0
        for shard in shards {
            let mesh = try shard.mesh()
            let report = mesh.inspect()
            let v = Float(report.signedVolume)
            guard report.closedAndOriented, v > 0 else { throw MeshError.invalidTopology }
            parts.append((shard, node.transform.point(report.bounds.center), v))
            volume += v
        }

        var output: [Spawn] = []
        // Limit scatter to a fraction of the incoming impact energy. The
        // shape-dependent spin and impulse are a visual fracture approximation.
        let speed = min(4, (0.24 * max(0, impact.energy - threshold) / impact.mass).squareRoot())
        for (i, (shard, center, v)) in parts.enumerated() {
            let mass = impact.mass * (v / volume)
            guard mass >= 0.00001 else { return nil }
            var part = Node(
                node.id + "-shard-" + String(i), name: node.name + " · " + String(i + 1),
                geometry: shard, material: node.material
            )
            .physical(mass: mass, bounce: 0.19, friction: 0.62)
            part.transform = node.transform
            let radius = center - node.transform.position
            let angle = Float(i) * 2.39996
            let jitter = Vector3(sin(angle), 0, cos(angle))
            let direction = (radius - impact.normal * dot(radius, impact.normal)).normalized(or: jitter)
            let kick = (direction + 0.42 * jitter + impact.normal * (0.45 + 0.25 * cos(angle))).normalized()
            let spin = cross(impact.normal, jitter) * min(16, speed * 9)
            output.append(Spawn(part, velocity: impact.velocity + kick * speed, angularVelocity: spin))
        }
        return output
    }

    public static func fragments(_ vase: Vase, pieces: Int) throws -> [Geometry] {
        guard (3...32).contains(pieces) else { throw SceneError.invalidField("pieces") }
        let profile = try vase.resolvedProfile()
        let rings = (profile.count - 4) / 2
        let segments = Int(vase.segments)
        let width = min(pieces, segments)
        let cuts = rings == 2 ? [0, 1, 2] : [0, max(1, 9 * rings / 32), max(2, 22 * rings / 32), rings]
        var result: [Geometry] = []
        for band in 0..<(cuts.count - 1) {
            let low = cuts[band]
            let high = cuts[band + 1]
            var section: [Point2] = []
            if low == 0 { section.append(profile[0]) }
            let range = vase.samples == nil && vase.bulge == 0 ? [low, high] : Array(low...high)
            for i in range { section.append(profile[1 + i]) }
            for i in range.reversed() { section.append(profile[profile.count - 2 - i]) }
            if low == 0 { section.append(profile[profile.count - 1]) }
            // Straight stretches in a sampled function can produce collinear
            // neighbours. A cut has to be a simple polygon for triangulation.
            if vase.samples != nil {
                var reduced: [Point2] = []
                for c in section {
                    while reduced.count >= 2 {
                        let b = reduced[reduced.count - 1]
                        let a = reduced[reduced.count - 2]
                        let u = b - a
                        let v = c - b
                        guard abs(u.x * v.y - u.y * v.x) <= (abs(u.x * v.y) + abs(u.y * v.x)) * 0.000001,
                            u.x * v.x + u.y * v.y > 0
                        else { break }
                        reduced.removeLast()
                    }
                    reduced.append(c)
                }
                section = reduced
            }
            let offset = band * max(1, segments / (width * 2))
            for i in 0..<width {
                let start = i * segments / width
                let end = (i + 1) * segments / width
                result.append(
                    .sector(
                        section: section, start: (offset + start) % segments, count: end - start,
                        divisions: segments))
            }
        }
        return result
    }
}
