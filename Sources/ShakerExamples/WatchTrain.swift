import Foundation
import ShakerAnimation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

extension PocketWatch {
    struct Wheel {
        var id: String
        var teeth: Int
        var spokes: Int
        var alloy: Material
        var center: Vector3
        var phase: Float
        var module: Float = 0.30
        var pitchRadius: Float { Float(teeth) * module / 2 }

        func mating(_ name: String, _ count: Int, _ arms: Int, _ metal: Material, at angle: Float) -> Wheel {
            let offset = pitchRadius + Float(count) * module / 2
            // The fraction of a tooth at one contact point complements
            // the fraction at the other, accounting for opposite directions.
            let contact = Float(teeth) * (angle - phase)
            let otherPhase = angle + .pi - (.pi - contact) / Float(count)
            return Wheel(
                id: name, teeth: count, spokes: arms, alloy: metal, center: center + polar(offset, angle, 0),
                phase: otherPhase, module: module)
        }
        var node: Node {
            let r = pitchRadius
            let bore = r - 3.15 * module
            let shape = SpurGear(teeth: teeth, module: module, boreRadius: bore, thickness: 0.58)
            return Node(id, name: "\(teeth) teeth  ·  " + id) {
                Node("rim", geometry: .spurGear(shape), material: alloy)
                wire("turn", bore + module * 0.55, module * 0.25, 0.288, gold)
                disk("hub", r * 0.278, 0.663, 0, alloy)
                for i in 0..<spokes {
                    let a = tau * Float(i) / Float(spokes)
                    let w = 0.238 + r * 0.045
                    bar("arm-\(i)", [bore, w, 0.459], polar(bore * 0.53, a, 0), alloy, 0.059).rotated(
                        a, around: axle)
                }
            }.positioned(center).rotated(phase, around: axle)
        }
    }

    static var train: [Wheel] {
        let barrel = Wheel(
            id: "Barrel", teeth: 44, spokes: 6, alloy: gold, center: [-6, 3.6986485, -0.829], phase: 0.17)
        let third = barrel.mating("Third", 30, 5, rose, at: 0)
        let fourth = third.mating("Fourth", 18, 4, silver, at: -0.731)
        let transfer = fourth.mating("Transfer", 24, 5, gold, at: -1.956)
        let escape = transfer.mating("Escape", 20, 5, rose, at: -2.986)
        return [barrel, third, fourth, transfer, escape]
    }

    static func bearing(_ id: String, _ radius: Float) -> Node {
        Node(id, name: "Jewel bearing") {
            disk("setting", radius, 0.261, 0, rose)
            wire("edge", radius * 0.869, 0.102, 0.112, gold)
            disk("stone", radius * 0.63, 0.183, 0.141, ruby)
            wire("cut", radius * 0.478, 0.094, 0.211, ruby)
            disk("pivot", radius * 0.193, 0.062, 0.239, silver)
        }
    }

    static var balance: Node {
        Node("regulator", name: "Balance & hairspring") {
            Node("wheel") {
                band("rim", 4.508, 4.972, 0.58, 0, gold)
                wire("stripe", 4.729, 0.061, 0.284, rose)
                for i in 0..<16 {
                    let a = tau * Float(i) / 16
                    bar("weight-\(i)", [0.594, 0.482, 0.401], polar(4.286, a, 0), silver, 0.076).rotated(
                        a, around: axle)
                }
                for i in 0..<3 {
                    let a = tau * Float(i) / 3
                    bar("arm-\(i)", [4.63, 0.42, 0.383], polar(2.31, a, 0), gold, 0.089).rotated(a, around: axle)
                }
            }
            let spiral: [Vector3] = (0...252).map { i in
                let t = Float(i) / 252
                return polar(0.85 + 3.13 * t, 7 * tau * t, 0.451)
            }
            Node("spring", geometry: .tube(path: spiral, radius: 0.095, sides: 7), material: silver)
            disk("arbor", 0.619, 1.6, 0.11, blue)
            bar("cock", [6.425, 1.27, 0.418], [-2.719, 0, 0.841], gold, 0.148)
            bearing("cap", 0.944).positioned([0, 0, 1.068])
            screw("screw", 0.482, angle: 0.781).positioned([-5.289, 0, 1.128])
        }.positioned([-7.816, -6.925, 0.19])
    }

    static var winding: Node {
        // The winding pair is stationary during normal playback.
        let ratchet = Wheel(
            id: "ratchet", teeth: 36, spokes: 6, alloy: silver, center: [1.48, 11.57, -0.26], phase: 0.21,
            module: 0.193)
        let crown = ratchet.mating("crown-wheel", 22, 5, gold, at: -0.176)
        return Node("winding", name: "Winding works") {
            ratchet.node
            crown.node
            for wheel in [ratchet, crown] {
                Node("cap-" + wheel.id) {
                    disk("cap", wheel.pitchRadius * 0.431, 0.396, 0.24, blue)
                    wire("rim", wheel.pitchRadius * 0.417, 0.069, 0.447, gold)
                    screw("pivot", wheel.pitchRadius * 0.229, angle: wheel.phase).positioned([0, 0, 0.466])
                }.positioned(wheel.center)
            }
            Node("stem", geometry: .cylinder(radius: 0.443, height: 7, segments: 20), material: silver)
                .positioned([0, 14.3, -1.0])
        }
    }

    static var lever: Node {
        Node("lever", name: "Pallet fork") {
            prism(
                "fork",
                [
                    [-2.29, 0.644], [-1.228, 0.341], [0.11, 0.302], [0.71, 1.94], [1.917, 2.383], [1.912, 1.996],
                    [1.016, 1.562], [0.517, 0], [1.016, -1.562], [1.912, -1.996], [1.917, -2.383], [0.71, -1.94],
                    [0.11, -0.302], [-1.228, -0.341], [-2.29, -0.644], [-2.063, -0.232], [-1.47, 0],
                    [-2.063, 0.232],
                ], 0.32, 0, silver)
            for i in 0..<2 {
                let s: Float = i == 0 ? 1 : -1
                bar("jewel-\(i)", [0.58, 0.614, 0.395], [1.891, 2.059 * s, 0], ruby, 0.086).rotated(
                    s * 0.38, around: axle)
            }
            bearing("axis", 0.632).positioned([0, 0, 0.29])
        }.rotated(0.104, around: axle).positioned([-2.647, -7.521, -0.651])
    }

    static var movement: Node {
        Node("movement", name: "Wheel train") {
            for (i, wheel) in train.enumerated() {
                wheel.node
                let x = wheel.center.x
                let y = wheel.center.y
                disk("axle-\(i)", 0.497, 2.46, 0, blue).positioned([x, y, -0.138])
                bearing("bearing-\(i)", i == 0 ? 1.183 : 0.864).positioned([x, y, 1.17])
                if i > 0 {
                    let direction = atan2(y, x)
                    let reach = 16.825 - Vector3(x, y, 0).length
                    let center = Vector3(x, y, 0.814) + polar(reach / 2, direction, 0)
                    bar("bridge-\(i)", [reach + 0.59, 1.273, 0.511], center, i % 2 == 0 ? rose : gold, 0.156)
                        .rotated(direction, around: axle)
                    screw("screw-\(i)", 0.461, angle: Float(i)).positioned(polar(15.414, direction, 1.109))
                }
            }
            let center = Wheel(
                id: "Center", teeth: 60, spokes: 5, alloy: gold, center: [0, 0, 0.163], phase: 0.412, module: 0.175
            )
            center.node
            center.mating("Pinion", 12, 4, silver, at: atan2(3.6986485, 5.1)).node
            disk("shaft", 0.837, 4.112, 0.762, blue)
            wire("collar", 0.972, 0.17, 0.587, silver)
            prism(
                "barrel-bridge",
                [
                    [-14.9, 7.42], [-13.96, 9.62], [-6.497, 5.59], [-4.139, 15.99], [-2.62, 16.3],
                    [-4.914, 3.812], [-6.294, 3.124],
                ], 0.48, 0.834, gold)
            screw("left-screw", 0.548, angle: 0.32).positioned([-13.4, 7.964, 1.127])
            screw("top-screw", 0.485, angle: -0.24).positioned([-3.577, 15.391, 1.127])
            winding
            lever
            balance
        }
    }

    public static func clip() -> Clip {
        let duration: Float = 12
        let rotation = Track.Target.rotation(axis: axle)
        func continuous(_ path: String, _ velocity: Float) -> Track {
            Track("watch/" + path, rotation, [Keyframe(0, 0), Keyframe(duration, velocity * duration)])
        }
        var tracks = [
            continuous("hands/hour", -tau / 43200),
            continuous("hands/minute", -tau / 3600),
        ]
        // The escapement advances in five equal beats per second. Bake
        // lock and release as separate keys so glTF preserves the dwell.
        func ticking(_ path: String, _ step: Float) -> Track {
            var keys = [Keyframe(0, 0)]
            for i in 1...60 {
                let t = Float(i) / 5
                keys.append(Keyframe(t - 0.049, Float(i - 1) * step))
                keys.append(Keyframe(t, Float(i) * step))
            }
            return Track("watch/" + path, rotation, keys)
        }
        for (i, wheel) in train.enumerated() {
            let sign: Float = i.isMultiple(of: 2) ? -1 : 1
            tracks.append(ticking("movement/" + wheel.id, sign * .pi / Float(wheel.teeth)))
        }
        // The third wheel and the 12-tooth pinion share a shaft. Their
        // 12-second period drives the 60-tooth wheel once a minute.
        tracks.append(ticking("movement/Center", -tau / 300))
        tracks.append(ticking("movement/Pinion", tau / 60))
        tracks.append(ticking("hands/second", -tau / 300))
        let keys: [Keyframe] = (0...480).map { i in
            Keyframe(Float(i) / 40, 2.39 * sin(Float(i) * tau / 16))
        }
        tracks.append(Track("watch/movement/regulator/wheel", rotation, keys))
        let fork = (0...60).flatMap { i -> [Keyframe] in
            let t = Float(i) / 5
            let a: Float = i.isMultiple(of: 2) ? 0.104 : -0.104
            return i == 0 ? [Keyframe(0, 0)] : [Keyframe(t - 0.049, -a - 0.104), Keyframe(t, a - 0.104)]
        }
        tracks.append(Track("watch/movement/lever", rotation, fork))
        return Clip("Five beats", duration: duration, tracks: tracks)
    }
}
