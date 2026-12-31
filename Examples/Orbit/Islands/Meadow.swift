import Foundation
import ShakerGeometry

extension IslandSite {
    static func observatory(radius: Float) -> Self {
        Self(-4.65, -4.5, radius: radius).turned(0.43)
    }

    var telescope: Self {
        Self(point(0.48, 2.66, 0.53), up: (x + 0.72 * y + 0.46 * z).normalized(), front: z)
    }
}

extension IslandArt {
    mutating func meadow() {
        observatory(.observatory(radius: radius))
        mill(.mill(radius: radius))
        orchard()
        guard !far else { return }
        track()
        blossoms()
        birdhouse()
    }

    // A brass telescope, verdigris bands and copper ribs above an ivory lantern room.
    private mutating func observatory(_ s: IslandSite) {
        shade(s, width: 1.92, height: 3.7)
        if far {
            lathe(s, [(-0.26, 1.4, 0), (2.1, 1.26, 0xffefcb), (2.85, 0.98, 0xd9613e),
                      (3.37, 0, 0xffae5d)], sides: 9)
            pole(s.point(0, 2.55, 0), s.point(1.4, 3.4, 0.4), 0.21, 0.25, 0x285064, 5)
            return
        }
        lathe(s, [(-0.28, 1.49, 0), (0.13, 1.49, 0x496076), (0.24, 1.31, 0xe49d65),
                  (1.52, 1.24, 0xffefce), (1.62, 1.34, 0x227073), (1.69, 1.38, 0xffb657),
                  (1.98, 1.27, 0x22455d), (2.07, 1.38, 0x278d87), (2.17, 1.39, 0xffb256),
                  (2.53, 1.29, 0xc25239), (2.91, 1.03, 0xeb7043), (3.19, 0.65, 0xf5904d),
                  (3.32, 0.18, 0xffb05f), (3.35, 0, 0xffc25b)], sides: near ? 20 : 12)
        for i in 0..<10 {
            let f = s.turned(Float(i) * .pi / 5)
            let door = i == 0
            let y: Float = door ? 0.59 : 0.96
            let width: Float = door ? 0.54 : 0.33
            block(f.moved(0, y, 1.27), [width, door ? 1.12 : 0.61, 0.12], 0x285466)
            block(f.moved(0, y + 0.07, 1.343), [width - 0.12, door ? 0.55 : 0.34, 0.026], 0xffcc70, glow: 0.45)
            if near {
                block(f.moved(0, 1.84, 1.33), [0.5, 0.17, 0.05], 0x9befe4, glow: 0.28)
                block(f.moved(0, y + 0.07, 1.37), [0.038, 0.37, 0.038], 0x714745)
                block(f.moved(0, y + 0.06, 1.37), [width - 0.09, 0.036, 0.038], 0x714745)
                for j in 0..<4 {
                    func point(_ i: Int) -> Vector3 {
                        let angle = Float(i) * 0.367
                        return f.point(0, 2.14 + sin(angle) * 1.22, cos(angle) * 1.4)
                    }
                    pole(point(j), point(j + 1), 0.033, 0.033, 0xffbc69, 4)
                }
            }
        }
        let tube = s.telescope
        lathe(tube, [(0, 0.26, 0), (0.72, 0.26, 0x245165), (0.79, 0.32, 0xffcb67),
                     (1.37, 0.34, 0x337581), (1.41, 0.39, 0xf6a852),
                     (1.55, 0.39, 0xffc664), (1.55, 0.3, 0x7e4a38), (1.57, 0, 0x193c5b)], sides: 12)
        pole(s.point(0, 3.25, 0), s.point(0, 3.93, 0), 0.065, 0.039, 0xffc265)
        mesh.sphere(s.point(0, 3.94, 0), .init(repeating: 0.14), tint(0xffe185), sides: 7, rings: 4, glow: 0.28)
        mesh.tri(s.point(0, 3.88, 0), s.point(-0.7, 3.71, 0.08), s.point(0, 3.54, 0), tint(0xe3443b))
    }

    private mutating func mill(_ s: IslandSite) {
        shade(s, width: 1.32, height: 3.8)
        lathe(s, [(-0.2, 1, 0), (0.38, 0.92, 0x378184), (2.6, 0.59, 0xffedbd),
                  (2.67, 0.85, 0x783e45), (3.67, 0, 0xda4931)], sides: far ? 7 : 12)
        let hub = s.point(0, 2.4, 0.92)
        pole(s.point(0, 2.4, 0.48), hub + 0.2 * s.z, 0.22, 0.13, 0x704445)
        guard !far else { return }
        for i in 0..<5 {
            let f = s.turned(Float(i) * 2 * .pi / 5)
            block(f.moved(0, 0.8, 0.831), [0.39, 0.56, 0.14], 0x265367)
            block(f.moved(0, 0.82, 0.915), [0.22, 0.33, 0.041], 0xffc567, glow: 0.36)
            block(f.moved(0, 0.53, 0.94), [0.58, 0.09, 0.12], 0xcc5841)
        }
        mesh.sphere(hub + 0.21 * s.z, .init(repeating: 0.164), tint(0xffbd47), sides: 7, rings: 4)
    }

    /// A meandering trail of honey limestone takes the eye through the launch gap.
    private mutating func track() {
        for i in -14...8 {
            let z = Float(i) * 0.66
            let x = 0.31 * sin(z * 0.72) + 0.06 * cos(Float(i) * 4)
            let s = site(x, z).turned(cos(z * 0.72) * 0.18)
            let color = [0xffdd92, 0xf8c989, 0xffe9b7, 0xeeb474][(i + 16) % 4]
            let width = 0.63 + 0.14 * cos(z * 6)
            paver(s, width, 0.305, color)
            if near && i % 2 == 0 {
                paver(site(x - width - 0.23, z + 0.24), 0.19, 0.16, 0xffdb99)
                paver(site(x + width + 0.13, z + 0.07), 0.14, 0.11, 0xffefbe)
            }
        }
    }

    private mutating func paver(_ s: IslandSite, _ width: Float, _ length: Float, _ color: Int) {
        var a = s.point(width, 0, 0).normalized() * (radius + 0.012)
        for i in 1...8 {
            let t = Float(i % 8) * .pi / 4
            let b = s.point(width * cos(t), 0, length * sin(t)).normalized() * (radius + 0.012)
            mesh.tri(s.point(0, 0.028, 0), b, a, tint(color))
            mesh.quad(a, b, b - s.y * 0.16, a - s.y * 0.16, tint(0xc38c55))
            a = b
        }
    }
}
