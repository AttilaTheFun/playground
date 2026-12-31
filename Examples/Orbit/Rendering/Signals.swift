import Foundation
import ShakerGeometry

extension OrbitMesh {
    /// Place clues and feedback directly in the world, so a replay from any
    /// direction still shows what pulled the traveler through the sky.
    mutating func signals(_ f: Flight, time t: Float, guide: WalkingGuide? = nil) {
        let gold = tint(0xffd16a), mint = tint(0x8affea)
        let pilot = f.position
        if f.trialWorld != nil { trials(f, time: t) }
        if let body = f.ground {
            let planet = f.planet(body)
            overtoneSparks(f, time: t)
            if let star = f.secretLocation(body), (pilot - star).length < 12 {
                let n = (star - planet.center).normalized()
                let tangent = cross(n, Vector3(0,1,0)).normalized()
                let spoke = Quaternion(axis: n, radians: t * 1.8).rotate(tangent)
                let center = star + n * (0.13 * sin(t * 3))
                let pink = tint(0xff80ba)
                halo(at: center, x: spoke * 0.66, y: n * 0.66, width: 0.09, color: pink, steps: 24)
                for j in 0..<4 {
                    let dir = Quaternion(axis: n, radians: Float(j) * 1.5708).rotate(spoke)
                    tube(center, center + dir * 0.45, 0.19, 0.01, pink, sides: 4, glow: 0.92)
                }
                for direction: Float in [1,-1] {
                    tube(center, center + n * direction * 0.55, 0.2, 0.01, gold, sides: 5, glow: 1)
                }
            }
            switch f.objective {
            case .cave, .beacon, .home, .ceiling, .returnToPad, .trial, .overtone:
                if f.objective == .home && f.countermelody == nil { homeStar(f, time: t) }
                if let guide {
                    paperArrow(guide, time: t)
                    break
                }
                let nearby = WalkingGuide.nearbyOvertone(f)
                let offset = (nearby ?? f.objectiveTarget) - pilot
                let n = f.normal
                let ahead = (offset - dot(offset,n)*n).normalized(or: f.forward)
                let side = cross(ahead,n).normalized()
                for i in 0..<2 {
                    let step = 1.0 + Float(i)*0.35
                    let tip = pilot + n*(0.11 - step*step/(2*planet.radius)) + ahead*step
                    let tail = tip - ahead * 0.245
                    let outward = nearby != nil || f.trail?.returning == false
                    let color = outward ? tint(i == 0 ? 0xff78b5 : 0xffd9ed) : (i == 0 ? gold : mint)
                    quad(tip + side*0.035, tail + side*0.28, tail + side*0.12, tip - side*0.05, color, glow: 0.98)
                    quad(tip - side*0.035, tail - side*0.28, tail - side*0.12, tip + side*0.05, color, glow: 0.98)
                }
            default: break
            }
        }
        let p = f.planet(.ember)
        if let pearl = f.tidePearl, (pilot - pearl).length < 18 {
            if f.goal == .tide && f.countermelody == nil {
                tidePearl(pearl, flight: f, time: t)
            } else {
                let a = Vector3(cos(t), 0, sin(t))
                sphere(pearl, [0.38, 0.38, 0.38], tint(0xffcbec), sides: 10, rings: 7, glow: 0.47)
                halo(at: pearl, x: a * 0.61, y: [0,0.53,0], width: 0.085, color: mint, steps: 21)
                halo(at: pearl, x: [0.65,0,0], y: [0,0,0.65], width: 0.061, color: gold, steps: 24)
            }
        }
        if let bell = f.ceilingBell, (pilot - p.center).length < p.radius + 16 {
            let n = (bell - p.center).normalized()
            let site = IslandSite(bell + n * 0.26, up: n, front: cross(n, p.rotation.rotate([1,0,0])))
            self.bell(site, id: .ember, size: 0.99, angle: 0.11 * sin(t * 3), power: 0)
            tube(bell + n * 0.78, bell + n * 1.03, 0.084, 0.08, mint, glow: 0.68)
            let foot = f.caveEntrance
            let n2 = (foot - p.center).normalized()
            let x = p.rotation.rotate([1,0,0])
            halo(at: foot + n2 * 0.1, x: x * 1.08, y: cross(n2,x) * 1.08,
                 width: 0.09, color: mint, steps: 24)
        }
        if f.objective == .resonance {
            let r: Float = f.chimeReady ? 1.81 : 1.41 + sin(t * 2) * 0.16
            halo(at: f.destination + [0,0.14,0], x: [r,0,0], y: [0,0,r], width: 0.13,
                 color: f.chimeReady ? mint : gold)
        }
        if f.toolTarget != nil && f.objective == .pearl, let pearl = f.tidePearl {
            gatherPearl(pearl, flight: f, time: t)
        } else if let target = f.toolTarget {
            let start = pilot + f.up * 0.81 + f.right * 0.31 + f.forward * 0.24
            let color = f.tool == .repel ? tint(0xff6d48) : mint
            tube(start, target, 0.018, 0.014, color, sides: 5, glow: 1)
            for i in 0..<9 {
                let phase = (t*1.3 + Float(i)/9).truncatingRemainder(dividingBy: 1)
                let a = phase * 12.56 - t * 3
                let axis = f.right * cos(a) + f.up * sin(a)
                let b = start + (target - start) * phase + axis * (sin(.pi * phase) * 0.18)
                tube(b, b + (target - start)*0.05, 0.03, 0.02, color, sides: 4, glow: 1)
            }
            halo(at: target, x: f.right * 0.32, y: f.forward * 0.32, width: 0.12, color: gold, steps: 22)
        }
        if f.ground == nil && f.speed > 3 {
            let tail = -f.velocity.normalized()
            for i in 0..<14 {
                let phase = (t * 1.85 + Float(i)/14).truncatingRemainder(dividingBy: 1)
                let side: Float = i % 2 == 0 ? 1 : -1
                let size = 0.048 * (1 - phase)
                let origin = pilot + f.up * 0.57 - f.forward * 0.28
                let pos = origin + f.right * side * (0.16 + phase * phase * 0.52)
                    + tail * (0.12 + phase * min(f.speed * 0.3, 3.3))
                tube(pos, pos + tail * 0.2, size, size * 0.3, i % 4 >= 2 ? mint : gold, sides: 4, glow: 1)
            }
        } else if f.landingAge < 0.64 {
            let k = f.landingAge / 0.64
            let r = 0.18 + k * 1.46
            halo(at: pilot + f.up * 0.038, x: f.right * r, y: f.forward * r,
                 width: (1-k) * 0.13, color: mint, steps: 31)
        }
    }

    /// The pearl condenses into the gauntlet as the bell's ring fills.
    /// A glint and two short crescents keep its outline clear in motion.
    private mutating func tidePearl(_ p: Vector3, flight f: Flight, time: Float) {
        let radius = 0.35 - 0.19 * f.pearlCharge
        let x = f.right * radius, y = f.up * radius, z = -f.forward * radius
        sphere(p, .init(repeating: radius), tint(0xfeafeb), sides: 12, rings: 7, glow: 0.29)
        let edge = tint(0xfff2ee)
        let shine = p + 0.41 * y - 0.31 * x + 0.79 * z
        sphere(shine, .init(repeating: radius * 0.21), edge, sides: 6, rings: 4, glow: 1)
        for sign: Float in [-1, 1] {
            halo(at: p, x: x * (sign * 1.25), y: y * (sign * 1.25), width: 0.082,
                 color: sign > 0 ? edge : tint(0x85ffea), start: time * 1.7, arc: 1.82, steps: 11)
        }
    }

    /// Bend the pull below the helmet when the pearl passes behind the
    /// traveler. The sparks run from the pearl back to the gauntlet.
    private mutating func gatherPearl(_ pearl: Vector3, flight f: Flight, time: Float) {
        let hand = f.position + f.up * 0.81 + f.right * 0.31 + f.forward * 0.34
        let side = min(1, max(-1, 2 * dot(pearl - f.position, f.right)))
        let bend = f.position + f.up * 0.34 + f.right * side + f.forward
        let mint = tint(0x82fff1)
        func path(_ u: Float) -> Vector3 {
            let v = 1 - u
            return pearl * (v * v) + bend * (2 * u * v) + hand * (u * u)
        }
        var a = pearl
        for i in 1...12 {
            let b = path(Float(i) / 12)
            let edge = cross(b - a, f.forward).normalized(or: f.right) * 0.014
            quad(a - edge, a + edge, b + edge, b - edge, mint, glow: 0.88)
            a = b
        }
        for i in 0..<6 {
            let phase = (time * 1.64 + Float(i) / 6).truncatingRemainder(dividingBy: 1)
            let p = path(phase)
            let r = sin(.pi * phase) * 0.048
            if r < 0.002 { continue }
            let x = f.right * r, y = f.up * (r * 1.44)
            quad(p - x, p + y, p + x, p - y, mint, glow: 1)
        }
    }
}
