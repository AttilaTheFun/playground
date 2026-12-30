import Foundation
import ShakerGeometry

private func vein(_ index: Int) -> Float {
    0.82 + 1.1 * Float(3 + 4 * index) / 18
}

extension IslandArt {
    /// Cross sections of fire agate in the recesses between the arch ribs.
    mutating func geodes() {
        for side: Float in [-1, 1] {
            for j in 0..<4 {
                let outward = EmberStrip.outward(vein(j))
                let h: Float = (j.isMultiple(of: 2) == (side > 0)) ? 1.36 : 2.15
                let center = Vector3(side * 2.38, 0, 0) + outward * (radius + h)
                let stone = IslandSite(center, up: [-side, 0, 0], front: outward)
                lathe(stone, [(-0.08, 0.49, 0), (0.046, 0.433, 0x271c42), (0.12, 0.367, 0xa4485f),
                              (0.13, 0.301, 0xe86c38), (0.079, 0.253, 0xffd375),
                              (0.06, 0, 0x742247)], sides: near ? 12 : 6, glow: 0.48)
                guard near else { continue }
                for tooth in 0..<10 {
                    let angle = Float(tooth) * (.pi / 5)
                    let a = stone.radial(angle)
                    let root = stone.origin + a * 0.278 + stone.y * 0.086
                    let flank = cross(a, stone.y) * 0.052
                    let peak = root + stone.y * (0.107 + 0.048 * cos(3.3 * angle)) - a * 0.134
                    let line = root - a * 0.144 - stone.y * 0.019
                    let glow = tint(tooth.isMultiple(of: 2) ? 0xffda5f : 0xff8538)
                    mesh.tri(root + flank, root - flank, peak, glow, glow: 0.78)
                    mesh.tri(root + flank, peak, line, tint(0xff5d2e), glow: 0.68)
                    mesh.tri(root - flank, line, peak, glow, glow: 0.52)
                }
            }
        }
    }
}

extension OrbitMesh {
    mutating func fireMoths(_ frame: IslandSite, radius: Float, time: Float, amount: Float) {
        for i in 0..<6 {
            let side: Float = i.isMultiple(of: 2) ? -1 : 1
            let phase = time * 1.28 + Float(i) * 3.78
            let angle = vein(i / 2) + 0.066 * sin(phase)
            let up = frame.y * cos(angle) + frame.z * sin(angle)
            let forward = cross(frame.x, up)
            let high = 1.89 + 0.395 * cos(phase * 1.85)
            let across = side * (1.974 + 0.023 * sin(phase * 2.47))
            let seat = frame.origin + frame.x * across + up * (radius + high)
            let axis = (up + 0.23 * sin(phase) * frame.x).normalized()
            let s = IslandSite(seat, up: axis, front: -forward)
            let light = i.isMultiple(of: 3) ? 0xffc75a : 0xff702a
            insect(s, size: 0.174 * amount, beat: phase * 6.9, pigment: light)
            for j in 0..<2 {
                let cycle = time * 2.71 + Float(j) * 0.5
                let age = cycle - floor(cycle)
                let w = 0.028 * amount * sin(.pi * age)
                guard w > 0.002 else { continue }
                let ember = s.point(0.041 * sin(phase + age), (0.14 + 0.48 * age) * amount, 0.018)
                let x = s.x * w, y = s.y * (1.77 * w)
                quad(ember - x, ember + y, ember + x, ember - y, tint(0xffd868), glow: 0.96)
            }
        }
    }
}
