import Foundation
import ShakerGeometry
import ShakerScene

typealias V = Vector3
typealias Q = Quaternion
typealias Row = SIMD4<Float>
func rgb(_ hex: Int) -> V { V(Float(hex >> 16), Float((hex >> 8) & 255), Float(hex & 255)) / 255 }
func P(_ x: Float, _ s: Float, _ h: Float = 0) -> V { V(x, Hill.base(s) + h, -s) }
func rand(_ n: Int) -> Float {
    var k = UInt32(truncatingIfNeeded: n) &* 747_796_405 &+ 2_891_336_453
    k = ((k >> ((k >> 28) + 4)) ^ k) &* 277_803_737
    return Float((k >> 22) ^ k) / 4_294_967_296
}
struct Soup {
    var data = [Row]()
    var origin = V.zero, rotation = Q.identity
    var backdrop: Float = 0
    mutating func point(_ a: V, _ c: V) {
        data.append(Row(a, backdrop))
        data.append(Row(c, 1))
    }
    mutating func tri(_ a: V, _ b: V, _ c: V, _ paint: V) {
        point(a, paint)
        point(b, paint)
        point(c, paint)
    }
    mutating func quad(_ a: V, _ b: V, _ c: V, _ d: V, _ color: V) {
        tri(a, b, c, color)
        tri(c, d, a, color)
    }
    mutating func stripe(_ a: V, _ b: V, _ wide: V, _ c: V) {
        quad(a - wide, a + wide, b + wide, b - wide, c)
    }
    mutating func prism(_ a: V, _ b: V, _ r: Float, _ end: Float, _ c: V, _ sides: Int = 6) {
        let up = (b - a).normalized()
        let right = cross(up, abs(up.z) > 0.95 ? V(1, 0, 0) : V(0, 0, 1)).normalized()
        let back = cross(up, right)
        var last = right
        for i in 1...sides {
            let theta = Float(i) * 6.2831853 / Float(sides)
            let dir = right * cos(theta) + back * sin(theta)
            let shade: Float = 0.79 + 0.21 * dot(last + dir, V(-0.5, 0.7, 0.4)) * 0.5
            quad(a + last * r, a + dir * r, b + dir * end, b + last * end, c * shade)
            if end > 0 { tri(b, b + dir * end, b + last * end, c) }
            last = dir
        }
    }
    mutating func disc(_ center: V, _ a: V, _ b: V, _ color: V, _ n: Int = 18) {
        var last = center + a
        for i in 1...n {
            let t = Float(i) * 6.2831853 / Float(n)
            let q = center + cos(t) * a + sin(t) * b
            tri(center, last, q, color)
            last = q
        }
    }
    mutating func backdropScene() {
        backdrop = 1
        // Camera-relative sky and layered alpine skyline.
        let stops: [(Float, Int)] = [
            (-480, 0xffc4ac), (-75, 0xffd6bc), (-5, 0xffb2a2), (57, 0xb09edc), (172, 0x508ce2), (480, 0x2266ac),
        ]
        for i in 1..<stops.count {
            let (y, c) = stops[i - 1]
            let (z, d) = stops[i]
            let a = V(-2600, y, -400)
            let b = V(2600, y, -400)
            let u = V(-2600, z, -400)
            let v = V(2600, z, -400)
            point(a, rgb(c))
            point(b, rgb(c))
            point(u, rgb(d))
            point(u, rgb(d))
            point(b, rgb(c))
            point(v, rgb(d))
        }
        disc([74, 4, -385], [31, 0, 0], [0, 31, 0], rgb(0xfff2c2), 64)
        for i in 0..<32 {
            let x = rand(i + 1340) * 700 - 350
            let y = rand(i + 1180) * 78 - 32
            let c = V(x, y, -360)
            disc(c, [rand(i + 400) * 28 + 6, 0, 0], [0, rand(i + 343) * 1.2 + 0.2, 0], rgb(0xffdfcd), 9)
        }
        for j in 0..<3 {
            let peaks = (-20...20).sorted { a, b in
                rand(a + j * 100 + 101) < rand(b + j * 100 + 101)
            }
            for i in peaks {
                let k = i + j * 100
                let x = Float(i) * 30 + rand(k) * 15
                let z = Float(j) * 54 - 320 + rand(k + 101) * 13
                let top = rand(k + 10) * 57 - 13 - Float(j) * 31 - 43 * max(0, 1 - abs(x - 54) / 78)
                let h = V(x, top, z)
                let l = V(x - 92, -159, z)
                let r = V(x + 125, -159, z)
                let m = V(x + rand(k + 918) * 35 - 20, -159, z + 35)
                let cool = rgb([0xb38fb6, 0x77759e, 0x445479][j])
                let hot = rgb([0xffc1b6, 0xd998a6, 0x7d749b][j])
                // Partition each face at the snow line. The white triangles
                // share only an edge with the rock below.
                let left = h + (l - h) * 0.26
                let edge = h + (m - h) * 0.38
                let right = h + (r - h) * 0.28
                quad(l, left, edge, m, cool)
                quad(m, edge, right, r, hot)
                tri(h, left, edge, rgb(0xe7dbf7) * Float(1 - 0.09 * Double(j)))
                tri(h, edge, right, rgb(0xffe2cb))
            }
        }
        backdrop = 0
    }
    mutating func pine(x: Float, s: Float, height h: Float) {
        let p = P(x, s, -0.18)
        let trunk = p + V(0, h * 0.39, 0)
        prism(p, trunk, h * 0.045, h * 0.035, rgb(0x352b50), 4)
        for j in 0...2 {
            let a = p + V(0, h * (0.18 + Float(j) * 0.205), 0)
            let b = a + V(0, 0.44 * h, 0)
            let r = (0.24 - Float(j) * 0.044) * h
            prism(a, b, r, 0, rgb([0x163958, 0x145069, 0x19707a][j]), 5)
            prism(a + V(0, h * 0.09, 0), b + V(0, h * 0.028, 0), r * 0.88, 0, rgb(0xdfefff), 5)
        }
        let shadow = p + V(0, 0.27, 0)
        stripe(shadow, shadow + V(h * 0.63, 0, 0), V(0, 0.05, 0.2), rgb(0x92b6e1))
    }
    mutating func section(_ n: Int) {
        let start = Float(n * 53)
        let widths: [Float] = [-95, -26, -12, -11.8, -10, 0, 10, 11.8, 12, 26, 95]
        let snow = [
            0xb1c7ea, 0xd6e4ff, 0x71a7df, 0xd9edff, 0xe9f5ff, 0xe9f5ff, 0xd9edff, 0x71a7df, 0xd6e4ff, 0xb1c7ea,
        ]
        for i in 0..<14 {
            let a = start + Float(i) * 53 / 14
            let b = start + Float(i + 1) * 53 / 14
            let u = Hill.center(a)
            let v = Hill.center(b)
            for k in 0..<(widths.count - 1) {
                let l = widths[k]
                let r = widths[k + 1]
                quad(P(u + l, a), P(u + r, a), P(v + r, b), P(v + l, b), rgb(snow[k]))
            }
            let seed = n * 331 + i * 17
            for k in 1...5 {
                let x = rand(seed + k) * 22 - 11
                let h = rand(seed + k + 10) * 0.085 + 0.02
                let p = P(u + x, a, 0.025)
                tri(p, p + V(h, 0, 0), P(v + x, b, 0.04), rgb(k % 2 == 0 ? 0xcaddee : 0xffffff))
            }
            for sign: Float in [-1, 1] {
                let m = seed + Int(sign) * 999
                let x = u + sign * (14 + rand(m) * 11)
                pine(x: x, s: a, height: 4 + rand(m + 33) * 10)
                if i % 3 == 0 {
                    let p = P(u + sign * 12, a)
                    prism(p, p + V(0, 1.55, 0), 0.07, 0.07, rgb(0x31416a), 4)
                    let paint = rgb((i + n) % 2 == 0 ? 0xff4368 : 0x18d6ce)
                    quad(
                        p + V(0, 1.55, 0), p + V(0, 0.75, 0), p + V(1.1 * sign, 0.95, 0),
                        p + V(1.1 * sign, 1.55, 0), paint)
                }
                if i == 7 {
                    let p = P(u + sign * 13, a)
                    prism(p, p + V(0, 6, 0), 0.09, 0.07, rgb(0x242c56))
                    let w = V(1.3 * sign, 0, 0)
                    quad(p + V(0, 6, 0), p + V(0, 1.4, 0), p + w + V(0, 2.2, 0), p + w + V(0, 6, 0), rgb(0x623de2))
                    for k in 0..<3 {
                        let q = p + V(0, 3.5 + Float(k) * 0.64, 0.03)
                        stripe(q, q + w + V(0, 0.47, 0), [0, 0.12, 0], rgb(0xffe271))
                    }
                }
            }
        }
        if n > 0 && n % 2 == 0 && start + 24 < Hill.finish {
            let id = n / 2
            func rail(_ i: Int) -> V {
                let d = Float(i)
                return P(Hill.railX(id, start + d), start + d, Hill.railHeight(d))
            }
            for k in 0..<24 {
                let a = rail(k)
                let b = rail(k + 1)
                prism(a, b, 0.135, 0.135, rgb(0xff247e), 8)
                stripe(a + V(0, 0.14, 0), b + V(0, 0.14, 0), [0.075, 0, 0], rgb(0xffec53))
                if k > 0 && k % 4 == 0 { prism(a, a - V(0, 1, 0), 0.11, 0.16, rgb(0x442964)) }
            }
        }
        for i in Hill.lanes.indices where Hill.lip(i) >= start && Hill.lip(i) < start + 53 {
            let x = Hill.lane(i)
            let lip = Hill.lip(i)
            func top(_ d: Float, _ w: Float, _ lift: Float = 0) -> V {
                P(x + w, lip - 11 + d, 2.5 * d * d / 121 + 0.035 + lift)
            }
            for j in 0..<11 {
                let a = Float(j)
                let b = a + 1
                quad(top(a, -3.5), top(a, 3.5), top(b, 3.5), top(b, -3.5), rgb(j == 10 ? 0xff5465 : 0x99e9fa))
                for sign: Float in [-1, 1] {
                    let k = 3.5 * sign
                    quad(P(x + k, lip - 11 + a), P(x + k, lip - 11 + b), top(b, k), top(a, k), rgb(0x2a569d))
                    quad(
                        top(a, k, 0.01), top(a, k * 0.9, 0.01), top(b, k * 0.9, 0.01), top(b, k, 0.01),
                        rgb(0x2b679f))
                    if j == 2 || j == 5 || j == 8 {
                        quad(
                            top(a, sign * 2, 0.05), top(b, sign * 2, 0.05), top(b + 1, 0, 0.05), top(b, 0, 0.05),
                            rgb(0x1758af))
                    }
                }
            }
        }
        if start <= Hill.finish && Hill.finish < start + 53 {
            let x = Hill.center(Hill.finish)
            for v: Float in [-12, 12] {
                let a = P(x + v, Hill.finish)
                prism(a, a + V(0, 9, 0), 0.45, 0.45, rgb(0xfc385a))
            }
            for i in 0..<24 {
                for j in 0..<2 {
                    let a = P(x - 12 + Float(i), Hill.finish, 7 + Float(j))
                    quad(
                        a, a + V(1, 0, 0), a + V(1, 1, 0), a + V(0, 1, 0),
                        rgb((i + j) % 2 == 0 ? 0x23234c : 0xffffff))
                }
            }
        }
    }
}
