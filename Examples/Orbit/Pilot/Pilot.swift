import Foundation
import ShakerGeometry
import ShakerWorld

/// Sample at the simulation's local time. Feed in distance as a stride
/// phase in radians so a pause, rewind or change in speed can't slide a foot.
struct PilotPose {
    let time, speed, airTime, landingAge, stride, lean, aim: Float
    let ground: PlanetID?
    let intro, titleTime: Float

    init(
        time: Float = 0, speed: Float = 0, airTime: Float = 0, landingAge: Float = 1,
        ground: PlanetID? = nil, stride: Float? = nil, lean: Float = 0, aim: Float = 0,
        intro: Float = 0, titleTime: Float = 0
    ) {
        self.time = time
        self.speed = max(0, speed)
        self.airTime = max(0, airTime)
        self.landingAge = max(0, landingAge)
        self.ground = ground
        self.stride = stride ?? time * 12
        self.lean = min(1, max(-1, lean))
        self.aim = min(1, max(0, aim))
        self.intro = min(1, max(0, intro))
        self.titleTime = titleTime
    }
}

private func pitch(_ a: Float) -> Quaternion { Quaternion(axis: [1, 0, 0], radians: a) }
private func yaw(_ a: Float) -> Quaternion { Quaternion(axis: [0, 1, 0], radians: a) }
private func roll(_ a: Float) -> Quaternion { Quaternion(axis: [0, 0, 1], radians: a) }

/// Local axes are +Y up, −Z forward. Origin is between the soles.
private struct Rig {
    private static let landing = TimeCurve<Float, Float>(keyframes: [
        Timed(0, at: 0), Timed(1, at: 0.10), Timed(0, at: 0.35)
    ]) { a, b, t in a + (b - a) * Curve.smooth(t) }

    // Keep the glide silhouette as the boots plant. X holds the arms open,
    // Y shifts the shoulders and the heavy projector in counterbalance.
    private typealias Balance = SIMD2<Float>
    private static func settle(_ keys: Timed<Balance, Float>...) -> TimeCurve<Balance, Float>? {
        let glide = Timed(Balance(1, 0), at: Float.zero)
        return TimeCurve(keyframes: [glide] + keys) { a, b, t in a + (b - a) * Curve.smooth(t) }
    }

    private static let ice = settle(
        Timed([1, 0.95], at: 0.18), Timed([0.48, -0.19], at: 0.44), Timed(.zero, at: 0.64))
    private static let water = settle(
        Timed([0.31, -0.21], at: 0.15), Timed([0.77, 0.38], at: 0.32), Timed(.zero, at: 0.59))
    private static let basalt = settle(Timed([0.52, -0.55], at: 0.10), Timed(.zero, at: 0.27))
    private static let brass = settle(
        Timed([0.66, 0.62], at: 0.12), Timed([0.41, -0.35], at: 0.26), Timed(.zero, at: 0.43))
    private static let grass = settle(Timed([0.71, 0.23], at: 0.13), Timed(.zero, at: 0.42))

    private static func balance(_ p: PilotPose) -> Balance {
        guard let ground = p.ground, p.airTime == 0, p.landingAge < 0.64 else { return .zero }
        let curve: TimeCurve<Balance, Float>?
        switch ground {
        case .meadow: curve = grass
        case .frost: curve = ice
        case .tide: curve = water
        case .ember: curve = basalt
        case .chime: curve = brass
        case .eclipse: return .zero
        }
        return curve?.value(at: p.landingAge) ?? .zero
    }

    let pose: PilotPose
    let jacket, head: Transform
    let running, flying, reaching, impact: Float
    let spread, sway: Float
    let swing, step: Float
    let greeting: Float

    init(_ p: PilotPose) {
        pose = p
        // Push off, lead with one hand, spread both arms to catch the new
        // gravity field. Let the shoulders settle a beat after the boots.
        flying = Curve.smooth(p.airTime, from: 0, to: 0.19)
        reaching = flying * Curve.smooth(p.airTime, from: 1.02, to: 0.39)
        impact = Self.landing?.value(at: p.landingAge) ?? 0
        let balance = Self.balance(p)
        spread = flying + balance.x
        sway = balance.y * (1 - p.aim)
        // Both soles take the load until the knees reach full compression.
        let planted = balance.x > 0 && p.landingAge < 0.10 ? 1 : impact
        running = min(1, p.speed / 4.8).squareRoot() * (1 - flying) * (1 - planted)
        swing = sin(p.stride) * running
        step = cos(p.stride) * running
        let breath = sin(p.time * 3.1)
        let rise = 0.006 * breath + 0.019 * abs(step) - 0.044 * running
        let hips = Vector3(0.017 * step, 0.440 + rise - 0.096 * impact, 0.045 * impact)
        let bow = 0.19 * running + 0.22 * (flying + balance.x * (1 - impact)) + 0.25 * reaching + 0.37 * impact
        // Pause at each end of a glance. The helmet leads the shoulders,
        // then the courier straightens up as soon as the player moves.
        let idle = (1 - running) * (1 - spread) * (1 - p.aim) * (1 - impact)
        let scan = sin(p.time * 0.87)
        // Meet the viewer's gaze, wave twice and settle. The title clock
        // freezes on Begin so a half-raised hand can lower as we turn.
        let phase = p.titleTime.truncatingRemainder(dividingBy: 9.5)
        greeting = idle * p.intro * Curve.smooth(phase, from: 0.16, to: 0.62)
            * Curve.smooth(phase, from: 2.15, to: 1.71)
        let look = idle * (scan < 0 ? -0.68 : 0.68) * Curve.smooth(abs(scan), from: 0.24, to: 0.93)
        let glance = look * (1 - p.intro) + idle * p.intro * (-0.23 + 0.13 * sin(p.titleTime * 0.87))
        let bank = -0.19 * p.lean - 0.04 * step - 0.11 * reaching + glance * 0.065 + greeting * 0.075 + 0.15 * sway
        let twist = 0.15 * swing + 0.17 * p.aim + 0.23 * glance
        let body = roll(bank) * yaw(twist) * pitch(-bow)
        jacket = Transform(position: hips, rotation: body)
        let facing = yaw(glance - 0.24 * p.lean) * roll(bank * 0.65 + 0.11 * glance)
        let tilt = 0.05 + 0.13 * reaching - 0.16 * impact + 0.022 * breath + abs(glance) * 0.13
        head = Transform(position: jacket.point([0, 0.634, 0]), rotation: facing * pitch(tilt))
    }

    func leg(_ side: Float, into m: inout OrbitMesh) {
        // One leg swings forward while the other stays in contact. Solve
        // for the knee on a circle equidistant from hip and ankle.
        let hip = jacket.point([side * 0.099, 0, 0])
        let lift = max(0, -step * side)
        let reach = side * ((0.25 - 0.063 * abs(swing)) * swing + 0.019 * (1 - flying))
        let tuck = side < 0 ? 0.124 * reaching : 0.040 * reaching
        let glide = (flying - reaching) * sin(pose.airTime * 3.2 - 1)
        let drift = 0.10 * flying + side * (0.141 * reaching + 0.065 * glide)
        let height = 0.085 + lift * 0.139 + tuck + 0.091 * flying + side * 0.017 * glide
        let ankle = Vector3(side * (0.116 + 0.065 * flying), height, reach + drift)
        let axis = (ankle - hip).normalized()
        let bend = Vector3(side * 0.13, 0, -1)
        let direction = (bend - axis * dot(axis, bend)).normalized()
        let radius = max(0, 0.195 * 0.195 - (ankle - hip).lengthSquared * 0.25).squareRoot()
        let knee = (hip + ankle) * 0.5 + direction * radius
        let toe = yaw(-side * 0.109) * pitch(-0.39 * lift - 0.36 * flying - 0.25 * reaching)
        m.attach(PilotSuit.thigh, at: hip, rotating: Quaternion(from: [0, 0, 1], to: knee - hip))
        m.attach(PilotSuit.shin, at: knee, rotating: Quaternion(from: [0, 0, 1], to: ankle - knee))
        m.attach(PilotSuit.boot, at: ankle, rotating: toe)
    }

    func arm(_ side: Float, into m: inout OrbitMesh) {
        let shoulder = jacket.point([side * 0.214, 0.251, 0])
        let aiming = side > 0 ? pose.aim : 0
        let drift = 0.07 * sin(pose.time * 4 + side)
        let glide = 1.43 + 0.17 * sin(pose.airTime * 4 + side)
        let extensionAngle = (0.26 + 0.13 * impact + drift) * (1 - spread)
            + glide * (flying - reaching) + (side < 0 ? 0.78 : 1.13) * reaching
            + 1.43 * (spread - flying) + side * 0.32 * sway
        let wave = side > 0 ? greeting : 0
        let opening = side * extensionAngle * (1 - aiming) + 1.72 * wave
        let lead = side * (swing * 0.74 + reaching * 1.57) + 0.49 * reaching
        let sweep = lead - 0.22 + 0.29 * impact + 0.22 * spread + 0.09 * side * (1 - spread)
        let angle = sweep * (1 - aiming) + 1.38 * aiming
        let elbow = 0.56 + 0.27 * running - 0.27 * spread
        let upper = pitch(angle) * roll(opening) * pitch(.pi / 2)
        let bend = wave > 0 ? wave * (0.96 + 0.34 * sin(11 * pose.titleTime)) : 0
        let lower = pitch(angle + elbow * (1 - aiming) + 0.36 * aiming - 0.64 * wave)
            * roll(opening * 0.79 + bend) * pitch(.pi / 2)
        let pivot = shoulder + upper.rotate([0, 0, 0.175])
        m.attach(PilotSuit.sleeve, at: shoulder, rotating: upper)
        m.attach(PilotSuit.cuff, at: pivot, rotating: lower)
        m.attach(side > 0 ? PilotSuit.projector : PilotSuit.glove, at: pivot, rotating: lower)
    }
}

private extension OrbitMesh {
    mutating func attach(_ part: OrbitMesh, at origin: Vector3, rotating q: Quaternion) {
        let x = SIMD4(q.rotate([1, 0, 0]), 0)
        let y = SIMD4(q.rotate([0, 1, 0]), 0)
        let z = SIMD4(q.rotate([0, 0, 1]), 0)
        let translation = SIMD4(origin, 1)
        for i in stride(from: 0, to: part.data.count, by: 3) {
            let p = part.data[i]
            let n = part.data[i + 1]
            data.append(translation + x * p.x + y * p.y + z * p.z)
            data.append(x * n.x + y * n.y + z * n.z)
            data.append(part.data[i + 2])
        }
    }
}

private extension Rig {
    func visor(into m: inout OrbitMesh) {
        let blink = Curve.smooth(abs(pose.time.truncatingRemainder(dividingBy: 4.6) - 3.78) / 0.099)
        let height = 0.008 + 0.044 * blink
        for side: Float in [-1, 1] {
            let center = head.point([0.104 * side, 0.004, -0.355])
            let right = head.direction([0.021, 0, 0.003 * side])
            let up = head.direction([0, height, 0])
            var previous = center + right
            for i in 1...10 {
                let a = Float(i) * (.pi / 5)
                let next = center + right * cos(a) - up * sin(a)
                m.tri(center, previous, next, tint(0xb3fff9), glow: 0.96)
                previous = next
            }
        }
    }

    func scarf(into m: inout OrbitMesh) {
        let wind = min(1, spread + running)
        let phase = pose.time * 6
        // Integrate a travelling wave from the knot. This preserves the
        // ribbon's length as it lifts away from the shoulder at speed.
        var center = jacket.point([-0.153, 0.358, 0.121])
        var lastTop = center, lastBottom = center
        var lastFold = center
        for i in 0...14 {
            let t = Float(i) / 14
            let wave = sin(phase - 8 * t)
            let lift = (wind - 0.69) * t + wave * (0.11 + 0.32 * t)
            let flow = Vector3(-0.85 + 0.17 * wind + 0.11 * wave, lift, 0.59 + wind * 0.24).normalized()
            if i != 0 { center += 0.048 * flow }
            let fold = center + Vector3(0, 0, 0.017) - (i == 14 ? 0.064 : 0) * flow
            let edge = Vector3(0.024 * wave, 0.066, -0.026 * wave)
            let top = center + edge
            let bottom = center - edge
            if i != 0 {
                let stripe = i == 10 || i == 12
                m.quad(lastTop, top, fold, lastFold, tint(stripe ? 0xffe7a1 : 0xff5027), glow: 0.27)
                m.quad(lastFold, fold, bottom, lastBottom, tint(stripe ? 0xffb83d : 0xde261b), glow: 0.21)
            }
            lastTop = top
            lastBottom = bottom
            lastFold = fold
        }
    }
}

enum Pilot {
    static func mesh(_ pose: PilotPose) -> OrbitMesh {
        var m = OrbitMesh()
        mesh(pose, into: &m)
        return m
    }

    static func mesh(_ pose: PilotPose, into m: inout OrbitMesh) {
        let rig = Rig(pose)
        m.data.removeAll(keepingCapacity: true)
        m.data.reserveCapacity(2200 * 9)
        m.attach(PilotSuit.jacket, at: rig.jacket.position, rotating: rig.jacket.rotation)
        m.attach(PilotSuit.pack, at: rig.jacket.position, rotating: rig.jacket.rotation)
        m.attach(PilotSuit.helmet, at: rig.head.position, rotating: rig.head.rotation)
        rig.visor(into: &m)
        rig.scarf(into: &m)
        for side: Float in [-1, 1] {
            rig.leg(side, into: &m)
            rig.arm(side, into: &m)
            if rig.flying > 0 {
                let base = rig.jacket.point([side * 0.169, -0.018, 0.195])
                let height = rig.flying * (0.09 + 0.04 * sin(24 * pose.time + side)) + 0.16 * rig.reaching
                let tip = base + rig.jacket.direction([0, -height, 0.021])
                m.tube(base, tip, 0.035 * rig.flying, 0, tint(0x6ffff4), sides: 6, glow: 0.97)
            }
        }
    }
}
