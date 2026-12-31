import Foundation
import ShakerGeometry

enum Islands {
    static func mesh(_ index: Int, radius: Float, detail: Int) -> OrbitMesh {
        var art = IslandArt(index, radius: radius, detail: detail)
        art.ground()
        switch index {
        case 0: art.meadow()
        case 1: art.frost()
        case 2: art.tide()
        case 3: art.ember()
        case 4: art.chime()
        default: break
        }
        return art.mesh
    }
}

/// Tangent coordinates on a globe. +z points back towards the launch camera.
struct IslandSite {
    var origin: Vector3
    let x: Vector3
    let y: Vector3
    let z: Vector3

    init(_ origin: Vector3, up: Vector3, front: Vector3) {
        self.origin = origin
        y = up
        x = cross(up, front).normalized()
        z = cross(x, y)
    }

    init(_ across: Float, _ along: Float, radius: Float) {
        let a = across / radius
        let b = along / radius
        let up = Vector3(sin(a), cos(a) * cos(b), cos(a) * sin(b))
        self.init(up * radius, up: up, front: [0, -sin(b), cos(b)])
    }

    static func mill(radius: Float) -> Self {
        Self(4.42, -5.35, radius: radius).turned(-0.53)
    }

    func point(_ u: Float, _ height: Float, _ v: Float) -> Vector3 {
        origin + x * u + y * height + z * v
    }

    func radial(_ angle: Float) -> Vector3 { x * cos(angle) + z * sin(angle) }

    func turned(_ angle: Float) -> Self {
        Self(origin, up: y, front: radial(.pi / 2 - angle))
    }

    func moved(_ u: Float, _ height: Float, _ v: Float) -> Self {
        Self(point(u, height, v), up: y, front: z)
    }
}

struct IslandArt {
    let radius: Float
    let detail: Int
    let index: Int
    let dark: Vector3
    let light: Vector3
    var mesh = OrbitMesh()

    init(_ index: Int, radius: Float, detail: Int) {
        self.radius = radius
        self.index = index
        self.detail = max(0, min(2, detail))
        let palette: (Int, Int)
        switch index {
        case 0: palette = (0x168f77, 0xbbe369)
        case 1: palette = (0x5856aa, 0xbcd8f4)
        case 2: palette = (0x204997, 0x2dd6ca)
        case 3: palette = (0x432849, 0xb64a39)
        default: palette = (0x271957, 0xab66cc)
        }
        dark = tint(palette.0)
        light = tint(palette.1)
        mesh.data.reserveCapacity([16000, 79000, 250000][self.detail])
    }

    var near: Bool { detail == 2 }
    var far: Bool { detail == 0 }

    /// Model a small sculpture on a level bench, then seat it on the globe.
    mutating func figure(at s: IslandSite, scale: Float, _ build: (inout OrbitMesh) -> Void) {
        let start = mesh.data.count
        build(&mesh)
        for i in stride(from: start, to: mesh.data.count, by: 3) {
            let p = mesh.data[i] * scale
            let n = mesh.data[i + 1]
            mesh.data[i] = SIMD4(s.point(p.x, p.y, p.z), 1)
            mesh.data[i + 1] = SIMD4(s.x * n.x + s.y * n.y + s.z * n.z, 0)
        }
    }

    // Use the same meridian for navigation, landmarks and the ground tessellation.
    func site(_ across: Float, _ along: Float) -> IslandSite {
        IslandSite(across, along, radius: radius)
    }

    /// Broad washes across the sphere and smaller, irregular flecks of paint.
    func pigment(_ n: Vector3) -> Vector3 {
        let wash = sin(n.x * 5 - n.y * 4 + 2 * sin(n.z * 5))
        let fleck = cos(17 * n.z + 2 * cos(n.x * 14)) * sin(15 * n.x + n.y * 12)
        if index == 1 {
            let seam = cos(n.z * 8 + 5 * sin(n.x * 3) + n.y * 7)
            let snow = n.y * 0.33 + wash * 0.27 + fleck * 0.14 + seam * 0.17
            let ice = dark + (tint(0x63bbe0) - dark) * (0.35 + 0.32 * wash)
            let band = min(1, max(0, 0.24 + snow))
            return ice + (light - ice) * band
        }
        if index == 2 {
            let current = sin(n.x * 8 + 2 * cos(n.z * 6) + 3 * n.y)
            let shoal = min(1, max(0, 0.47 + wash * 0.27 + current * 0.19 + fleck * 0.08))
            return dark + (light - dark) * shoal
        }
        if index == 3 {
            let crust = min(1, max(0, 0.25 + wash * 0.24 + fleck * 0.19))
            return dark + (light - dark) * crust
        }
        let t = 0.49 + wash * 0.22 + n.y * 0.16 + fleck * 0.11
        return dark + (light - dark) * t
    }

    mutating func ground() {
        let rows = [12, 22, 36][detail]
        let steps = rows * 2
        typealias Sample = (n: Vector3, color: Vector3)
        func row(_ j: Int) -> [Sample] {
            let a = Float(j) * .pi / Float(rows) - .pi / 2
            let r: Float = j == 0 || j == rows ? 0 : cos(a)
            return (0..<steps).map { i in
                let b = Float(i) * .pi / Float(rows)
                let n = Vector3(sin(a), cos(b) * r, sin(b) * r)
                return (n, pigment(n))
            }
        }
        var left = row(0)
        for j in 1...rows {
            let right = row(j)
            for i in 0..<steps {
                let k = (i + 1) % steps
                if j > 1 {
                    for v in [left[i], left[k], right[i]] { mesh.vertex(v.n * radius, v.n, v.color) }
                }
                if j < rows {
                    for v in [right[i], left[k], right[k]] { mesh.vertex(v.n * radius, v.n, v.color) }
                }
            }
            left = right
        }
    }

    /// Soft contact and cast shadow projected onto the local curved surface.
    mutating func shade(_ base: IslandSite, width: Float, height: Float) {
        guard !far else { return }
        let s = base.turned(0.44)
        let offset = min(radius * 0.16, height * 0.26)
        let reach = width + offset
        let steps = near ? 12 : 8
        let ink = tint(index == 1 ? 0x4058a4 : 0x123960)
        let center = s.point(offset * 0.5, 0, 0).normalized()
        let middle = pigment(center) * 0.32 + ink * 0.32
        let lift = radius + (near ? 0.013 : 0.038)
        func edge(_ i: Int) -> Vector3 {
            let a = Float(i % steps) * 2 * .pi / Float(steps)
            return s.point(offset + reach * cos(a), 0, width * sin(a)).normalized()
        }
        var a = edge(0)
        for i in 1...steps {
            let b = edge(i)
            mesh.vertex(center * lift, center, middle)
            mesh.vertex(b * lift, b, pigment(b))
            mesh.vertex(a * lift, a, pigment(a))
            a = b
        }
    }

    /// Stacked rings can make roofs, stonework, trees and the metalwork of a telescope.
    mutating func lathe(_ s: IslandSite, _ levels: [(Float, Float, Int)], sides: Int, glow: Float = 0) {
        var a = s.x
        for i in 1...sides {
            let b = i == sides ? s.x : s.radial(Float(i) * 2 * .pi / Float(sides))
            for j in 1..<levels.count {
                let bottom = levels[j - 1], top = levels[j]
                let u = s.origin + s.y * bottom.0
                let v = s.origin + s.y * top.0
                let c = tint(top.2)
                if bottom.1 > 0 {
                    mesh.tri(u + a * bottom.1, v + a * top.1, u + b * bottom.1, c, glow: glow)
                }
                if top.1 > 0 {
                    mesh.tri(v + a * top.1, v + b * top.1, u + b * bottom.1, c, glow: glow)
                }
            }
            a = b
        }
    }

    mutating func block(_ s: IslandSite, _ size: Vector3, _ color: Int, glow: Float = 0) {
        let x = s.x * (size.x / 2), y = s.y * (size.y / 2), z = s.z * (size.z / 2)
        let c = tint(color)
        for (u, v, w) in [(x, y, z), (y, z, x), (z, x, y)] {
            for sign: Float in [-1, 1] {
                let p = s.origin + w * sign
                mesh.quad(p - u - v * sign, p + u - v * sign, p + u + v * sign, p - u + v * sign, c, glow: glow)
            }
        }
    }

    mutating func pole(_ a: Vector3, _ b: Vector3, _ lo: Float, _ hi: Float,
                       _ color: Int, _ sides: Int = 6, glow: Float = 0) {
        mesh.tube(a, b, lo, hi, tint(color), sides: sides, glow: glow)
    }
}
