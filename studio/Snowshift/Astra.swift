import Foundation
import ShakerGeometry
import ShakerScene

struct RiderMesh {
    let orb: Mesh
    let cube: Mesh
    init() throws {
        orb = try .sphere(radius: 1, segments: 10, rings: 7)
        cube = try .box(size: [2, 2, 2])
    }
    func geometry(_ ride: Ride, _ time: Float) -> Soup {
        var soup = Soup()
        soup.data.reserveCapacity(38000)
        let s = ride.s
        let x = ride.x
        let y = ride.y
        for k in max(0, Int(s / 16) - 2)...min(100, Int(s / 16) + 8) where k < 100 && !ride.collected.contains(k) {
            let (gx, gs) = Hill.gem(k)
            let p = V(gx, Hill.ground(gx, gs) + 1 + 0.13 * sin(time * 3 + Float(k)), -gs)
            for i in 0..<6 {
                let a = Float(i) * 1.0472 + time * 2
                let b = a + 1.0472
                let u = p + V(cos(a) * 0.37, 0, sin(a) * 0.37)
                let v = p + V(cos(b) * 0.37, 0, sin(b) * 0.37)
                soup.tri(p + V(0, 0.58, 0), u, v, rgb(i % 2 == 0 ? 0xffe66e : 0xfffcaf))
                soup.tri(p - V(0, 0.58, 0), u, v, rgb(i % 2 == 0 ? 0xff7a0e : 0xffbb00))
            }
            soup.disc(V(gx, Hill.ground(gx, gs) + 0.065, -gs), [0.45, 0, 0], [0, 0.08, 0.28], rgb(0xabc5e6), 8)
        }
        let slope = Hill.slope(s)
        let rise = Hill.ramp(x, s)
        let grade = ride.grounded ? slope + sqrt(10 * rise) / 11 : slope * 0.35
        let pitch = atan(grade)
        let ground = Hill.ground(x, s)
        let shadow = V(x + 0.16, max(ground, Hill.base(s)) + 0.06, -s)
        let along = V(-ride.lateral * 0.03, -(slope + sqrt(10 * rise) / 11), 1)
        soup.disc(shadow, [0.44, 0, 0], along * 1.1, rgb(0x7090c4))
        soup.disc(shadow + V(0.4, 0.01, 0), [0.7, 0, 0], along * 0.4, rgb(0x7090c4))
        let p = ride.pose
        let speed = ride.speed
        let tuck = p.w
        let t = time * 4
        let slip = ride.wipe > 0 ? min(1, ride.wipe * 4) : 0
        let tilt = Q(axis: [1, 0, 0], radians: pitch)
        let yaw = Q(axis: [0, 1, 0], radians: 0.25 + ride.slide * 1.27 - atan2(ride.lateral, max(12, speed)))
        let roll = Q(axis: [0, 0, 1], radians: -ride.bank * 0.32 - slip * 1.38)
        let airborne =
            Q(axis: [1, 0, 0], radians: p.x * 6.283185)
            * Q(axis: [0, 1, 0], radians: p.y * 6.283185)
            * Q(axis: [0, 0, 1], radians: p.z * 6.283185)
        let basis = tilt * yaw * roll * airborne
        let pivot = V(0, 0.78 - 0.2 * tuck, 0)
        let root = V(x, y + 0.16 - slip * 0.56, -s) + pivot - basis.rotate(pivot)
        func world(_ point: V) -> V { root + basis.rotate(point) }
        let navy = rgb(0x1b1f44)
        let pants = rgb(0x254574)
        let shell = rgb(0xff521d)
        let gold = rgb(0xffad25)
        let cyan = rgb(0x20eee1)
        let white = rgb(0xfff3de)
        func ball(_ a: V, _ scale: V, _ paint: V, _ q: Q = .identity) {
            soup.mesh(orb, at: world(a), rotation: basis * q, size: scale, color: paint)
        }
        func box(_ a: V, _ scale: V, _ paint: V, _ q: Q = .identity) {
            soup.mesh(cube, at: world(a), rotation: basis * q, size: scale, color: paint)
        }
        func limb(_ a: V, _ b: V, _ r: Float, _ c: V) {
            soup.prism(world(a), world(b), r, r * 0.86, c, 8)
            ball(b, V(repeating: r * 0.94), c)
        }
        // Upturned nose and tail, with a bright edge and two bindings.
        func edge(_ i: Int, _ side: Float) -> V {
            let z = Float(i) * 0.11
            let tip = max(0, abs(z) - 0.70)
            return world(V(side * (0.203 + 0.02 * abs(z) - tip * tip * 1.95), 2 * tip * tip, z))
        }
        for i in -9..<9 {
            let a = edge(i, -1)
            let b = edge(i, 1)
            let c = edge(i + 1, 1)
            let d = edge(i + 1, -1)
            let down = basis.rotate([0, -0.045, 0])
            soup.quad(a, b, c, d, abs(i) > 6 ? cyan : i % 3 == 0 ? rgb(0xffbb33) : navy)
            soup.quad(a + down, b + down, c + down, d + down, rgb(0xff3773))
            soup.quad(a, d, d + down, a + down, cyan)
            soup.quad(b, c, c + down, b + down, cyan)
        }
        let bob = 0.028 * sin(t) - tuck * 0.23 - (ride.boosting ? 0.13 : 0)
        let hip = V(0.06, 0.72 + bob, 0.03)
        let neck = hip + V(-0.12, 0.54, -0.14)
        for sign: Float in [-1, 1] {
            let foot = V(-0.035, 0.108, 0.33 * sign)
            box(foot, [0.194, 0.095, 0.103], navy, Q(axis: [0, 1, 0], radians: 0.24 * sign))
            box(foot + V(0, 0.047, 0), [0.088, 0.084, 0.123], cyan)
            let knee = V(-0.16 - tuck * 0.16, 0.44 + bob * 0.35, 0.39 * sign)
            limb(hip + V(0, 0, sign * 0.1), knee, 0.157, pants)
            limb(knee, foot, 0.123, navy)
            ball(knee, [0.135, 0.125, 0.14], pants)
        }
        ball(hip, [0.254, 0.178, 0.26], navy)
        for j in 0..<4 {
            let q = Float(j) / 4
            ball(hip + (neck - hip) * (q + 0.1), [0.281, 0.175, 0.314], j == 3 ? gold : shell)
        }
        for a: Float in [-1, 1] {
            let shoulder = neck + V(a * 0.147, -0.084, 0.18 * a)
            var elbow = shoulder + V(a * 0.295, -0.158 + ride.bank * a * 0.23, 0.123 * a)
            elbow.y -= tuck * 0.13
            let hand = elbow + V(0.21 * a, -0.065 + 0.11 * sin(t + a) - 0.21 * tuck, 0.115 * a)
            limb(shoulder, elbow, 0.128, shell)
            limb(elbow, hand, 0.106, gold)
            ball(hand, [0.115, 0.13, 0.117], navy)
        }
        let head = neck + V(0, 0.247, -0.048)
        ball(neck, [0.285, 0.151, 0.274], rgb(0xb42538))
        ball(head, [0.254, 0.253, 0.248], navy)
        ball(head + V(0, 0.079, 0), [0.271, 0.218, 0.271], white)
        ball(head + V(0, 0.09, 0), [0.066, 0.218, 0.28], rgb(0xff4225))
        ball(head + V(-0.04, 0, -0.166), [0.25, 0.117, 0.158], cyan)
        ball(head + V(0, 0.027, 0), [0.28, 0.057, 0.275], navy)
        let tail = neck + V(0, 0, 0.18)
        for i in 0..<9 {
            func end(_ j: Int) -> V {
                let k = Float(j) / 9
                return world(
                    tail + V(k * (0.32 + 0.25 * sin(t + k * 4)), 0.025 + k * 0.1 * cos(t * 2 + k * 6), k * 0.85))
            }
            soup.stripe(end(i), end(i + 1), basis.rotate([0.082, 0.022, 0]), i == 7 ? white : rgb(0xf42b53))
        }
        if ride.rail != nil {
            for i in 0..<23 {
                let u = (time * 3.4 + rand(i)).truncatingRemainder(dividingBy: 1)
                let q = V(x + (rand(i + 233) - 0.5) * u * 2, y + u * (1 - u) * 1.3 + 0.13, -s + u * 2.2)
                soup.tri(q, q + V(0, 0.045, 0), q + V(0.02, 0.07, 0.18), rgb(i % 2 == 0 ? 0xffc928 : 0xff624b))
            }
        } else if ride.grounded && ride.phase != .ready {
            for i in 0..<30 {
                let u = (time * 2.2 + rand(i)).truncatingRemainder(dividingBy: 1)
                let f = s - u * speed * 0.29
                let side = rand(i + 321) - 0.5
                let h = u * (1 - u) * (1.2 + abs(ride.bank) * 2)
                let q = P(x + side * (0.4 + 2 * u) - ride.lateral * u * 0.25, f, 0.17 + h)
                let scale = 0.083 * (1 - u)
                soup.tri(
                    q + V(0, scale, 0), q + V(scale, 0, 0), q - V(scale, 0, 0),
                    ride.boosting ? cyan : rgb(0xffffff))
            }
        }
        return soup
    }
}
extension Soup {
    mutating func mesh(_ model: Mesh, at position: V, rotation: Q, size: V, color: V) {
        var rows = [Row]()
        rows.reserveCapacity(model.vertices.count * 2)
        for v in model.vertices {
            let n = rotation.rotate(v.normal)
            let l = max(0, dot(n, V(-0.45, 0.74, 0.5)))
            let tint = color * (0.71 + l * 0.32) + V(repeating: l * l * l * 0.075)
            rows.append(Row(position + rotation.rotate(size * v.position), 0))
            rows.append(Row(tint, 1))
        }
        for i in model.indices {
            let k = Int(i) * 2
            data.append(rows[k])
            data.append(rows[k + 1])
        }
    }
}
