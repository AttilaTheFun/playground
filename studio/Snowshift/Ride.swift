import Foundation

// Downhill distance is -Z. Time is simulated in 120 Hz ticks.
struct Move {
    let name: String
    let frames: [SIMD4<Float>]
    let duration: Float
    let points: Int
    static let spin = Move(
        name: "Spin",
        frames: (0...64).map { i in
            let t = Float(i) / 64
            return SIMD4(0, t * t * (3 - 2 * t), 0, 4 * t * (1 - t))
        }, duration: 0.69, points: 360)
    static let grab = Move(
        name: "Melon",
        frames: (0...64).map { i in
            let t = Float(i) / 64
            let k = 4 * t * (1 - t)
            return SIMD4(0.04 * k, -0.09 * k, 0.065 * k, k)
        }, duration: 0.52, points: 220)

    static let backflip: Move = {
        let values = (0...64).flatMap { index -> [Float] in
            let t = Float(index) / 64
            return [0, 1, 2, 3].map { Backflip(t, $0) }
        }
        // This is a compiled-in, tested move.
        return try! validated("Backflip", values)
    }()

    static func validated(_ name: String, _ values: [Float]) throws -> Move {
        guard values.count == 260, values.allSatisfy({ $0.isFinite && abs($0) <= 2 }) else {
            throw Issue("Expected 65 poses within two turns")
        }
        var poses = [SIMD4<Float>]()
        for i in stride(from: 0, to: 260, by: 4) {
            let v = SIMD4(values[i], values[i + 1], values[i + 2], values[i + 3])
            guard (0...1.001).contains(v.w) else { throw Issue("Tuck must be between zero and one") }
            let last = poses.last ?? .zero
            for k in 0..<4 where abs(v[k] - last[k]) > 0.13 { throw Issue("Discontinuous motion") }
            poses.append(v)
        }
        let end = poses[64]
        for k in 0..<4 {
            guard abs(poses[0][k]) < 0.001, abs(end[k] - (k == 3 ? 0 : end[k].rounded())) < 0.001 else {
                throw Issue("Start at zero and finish upright")
            }
        }
        guard values.contains(where: { abs($0) > 0.05 }) else { throw Issue("Empty move") }
        let turns = Int((abs(end.x) + abs(end.y) + abs(end.z)).rounded())
        return Move(name: name, frames: poses, duration: 0.61 + Float(turns) * 0.13, points: 240 + turns * 220)
    }
    func pose(_ t: Float) -> SIMD4<Float> {
        let x = min(64, max(0, t * 64))
        let i = min(63, Int(x))
        return frames[i] + (frames[i + 1] - frames[i]) * (x - Float(i))
    }
}
struct Issue: Error, CustomStringConvertible {
    var description: String
    init(_ text: String) { description = text }
}

enum Hill {
    static let finish: Float = 1620
    static func center(_ s: Float) -> Float { 11 * sin(s * 0.024) - 8 * sin(s * 0.013) }
    static func base(_ s: Float) -> Float { -0.285 * s + 1.7 * sin(s * 0.068) }
    static func slope(_ s: Float) -> Float { -0.285 + 0.1156 * cos(s * 0.068) }
    static let lanes: [Float] = [-5.4, -5, 5, 0, 4, -4, 0, 6, -6, 0, 4, 0, -5, 5, 0]
    static func lip(_ i: Int) -> Float { 52 + Float(i) * 106 }
    static func lane(_ i: Int) -> Float { center(lip(i)) + lanes[i] }
    static func railX(_ i: Int, _ s: Float) -> Float { center(s) + (i % 2 == 0 ? 5.5 : -5.5) }
    static func railHeight(_ d: Float) -> Float { min(1, min(d, 24 - d) * 0.25) }
    static func gem(_ i: Int) -> (Float, Float) {
        let s = Float(i) * 16 + 18
        let j = max(0, min(lanes.count - 1, Int((s + 1) / 106)))
        return (abs(s - lip(j)) < 24 ? lane(j) : center(s) + 5 * sin(s * 0.057), s)
    }
    static func ramp(_ x: Float, _ s: Float) -> Float {
        let i = Int((s + 54) / 106)
        if !lanes.indices.contains(i) || abs(x - lane(i)) > 3.5 { return 0 }
        let t = (s - lip(i) + 11) / 11
        return (0...1).contains(t) ? 2.5 * t * t : 0
    }
    static func ground(_ x: Float, _ s: Float) -> Float { base(s) + ramp(x, s) }
}
struct Ride {
    enum Phase { case ready, riding, paused, finished }
    var phase = Phase.ready
    var s: Float = 0, x: Float = 0, y: Float = 0, speed: Float = 18, lateral: Float = 0, vy: Float = 0
    var elapsed: Float = 0, airtime: Float = 0, wipe: Float = 0, boost: Float = 0.45
    var grounded = true, boosting = false
    var score = 0, pending = 0, combo = 0, gems = 0, best = 0, falls = 0
    var bank: Float = 0, toast = "", toastTime: Float = 0
    var active: Move?, moveTime: Float = 0, queue: Move?, queuedFor: Float = 0
    var pose: SIMD4<Float> {
        guard let m = active else { return .zero }
        return m.pose(moveTime / m.duration)
    }
    var collected = Set<Int>()
    var streak = 0
    var rail: Int?
    var slide: Float = 0
    var surge: Float = 0
    var medal: String {
        if score >= 15000 { return "GOLD" }
        if score >= 9000 { return "SILVER" }
        if score >= 4500 { return "BRONZE" }
        return "FINISH"
    }
    mutating func say(_ message: String) {
        toast = message
        toastTime = 1.1
    }
    mutating func start() {
        let record = best
        self = Ride()
        best = record
        phase = .riding
    }
    mutating func crash() {
        rail = nil
        wipe = 0.83
        speed = 9
        pending = 0
        combo = 0
        streak = 0
        falls += 1
        active = nil
        queue = nil
        boost = max(0, boost - 0.17)
        say("BAIL")
    }
    mutating func tick(steer: Float, jump: Bool, brake: Bool, charge: Bool, trick: Move?) {
        guard phase == .riding else { return }
        let dt: Float = 1 / 120
        elapsed += dt
        toastTime -= dt
        wipe = max(0, wipe - dt)
        if let trick, wipe == 0 {
            queue = trick
            queuedFor = 0.4
        }
        queuedFor -= dt
        if queuedFor < 0 { queue = nil }
        boosting = charge && boost > 0 && wipe == 0
        if boosting { boost = max(0, boost - dt * 0.28) }
        let goal: Float = wipe > 0 ? 9 : brake ? 13 : boosting ? 39 : 24 + min(4, s / 320)
        speed += (goal - speed) * dt * (boosting ? 3 : 1.3)
        surge += ((boosting ? 1 : 0) - surge) * dt * 6
        // Match the curve when coasting. Hold a line through the first jump.
        let center = Hill.center(s)
        let path = (Hill.center(s + 2) - center) * 0.5 * speed
        let recovery = path + (center - x) * 1.25
        let coast: Float = s < 57 ? 0 : path + (center - x) * 0.47
        let aim: Float = wipe > 0 ? recovery : coast + steer * 16 + abs(steer) * (path * 0.55 - coast)
        lateral += (aim - lateral) * dt * (grounded ? 7 : 3.5)
        bank += (steer - bank) * dt * 6
        let prev = s
        let wasGrounded = grounded
        s = min(Hill.finish, s + speed * dt)
        x += lateral * dt
        let offset = x - Hill.center(s)
        if abs(offset) > 11.6 {
            x = Hill.center(s) + (offset > 0 ? 11.5 : -11.5)
            lateral = 0
            if wipe == 0 { crash() }
        }
        var floor = Hill.ground(x, s)
        // Enter on the low end of the pink rail. A jump spends the grind
        // as the first move in a new aerial combo. A clean exit banks it.
        let railID = Int(s / 106)
        let distance = s - Float(railID) * 106
        if rail == nil && railID > 0 && distance < 1.5 && grounded && !jump && wipe == 0
            && abs(x - Hill.railX(railID, s)) < 1.45
        {
            rail = railID
            say("BOARDSLIDE")
        }
        if let id = rail {
            let pathX = Hill.railX(id, s)
            lateral = (pathX - Hill.railX(id, prev)) / dt
            x = pathX
            floor = Hill.base(s) + Hill.railHeight(distance)
            if jump || distance >= 24 {
                rail = nil
                floor = Hill.base(s)
                let points = Int(min(24, distance) * 15)
                if jump {
                    pending = points
                    combo = 1
                } else {
                    score += points
                    boost = min(1, boost + 0.15)
                    say("SLIDE  +" + String(points))
                }
            }
        }
        slide += ((rail == nil ? 0 : 1) - slide) * dt * 14
        if grounded && rail == nil && floor - y > 0.38 {
            // Deflect off a ramp wall instead of teleporting to the top.
            let lane = Hill.lane(Int((s + 54) / 106))
            let side: Float = x < lane ? -1 : 1
            x = lane + side * 3.51
            lateral = side * 3
            floor = Hill.base(s)
        }
        let i = Int((prev + 54) / 106)
        let takeoff =
            Hill.lanes.indices.contains(i) && prev <= Hill.lip(i) && s > Hill.lip(i)
            && abs(x - Hill.lane(i)) <= 3.5
        if grounded && wipe == 0 && (jump || takeoff) {
            vy = Hill.slope(s) * speed + (takeoff ? 14 : 9.8)
            grounded = false
        }
        if !grounded {
            airtime += dt
            vy -= 19 * dt
            y += vy * dt
            if y <= floor { grounded = true }
        }
        if !grounded && wipe == 0 {
            if active == nil, let m = queue {
                active = m
                moveTime = 0
                queue = nil
                say(m.name.uppercased())
            }
            if let m = active {
                moveTime += dt
                if moveTime >= m.duration {
                    combo += 1
                    pending += m.points * combo
                    active = nil
                    say(m.name.uppercased() + "  ×" + String(combo))
                }
            }
        }
        if grounded {
            y = floor
            vy = 0
            if !wasGrounded {
                if let m = active, moveTime / m.duration >= 0.92,
                    abs(pose.x - pose.x.rounded()) < 0.09, abs(pose.z - pose.z.rounded()) < 0.09
                {
                    pending += m.points * (combo + 1)
                    active = nil
                }
                if active != nil {
                    crash()
                } else if pending > 0 {
                    streak += 1
                    let bonus = pending + Int(airtime * 90) + min(5, streak - 1) * 50
                    score += bonus
                    boost = min(1, boost + 0.26)
                    say((streak > 1 ? String(streak) + " STREAK" : "LANDED") + "  +" + String(bonus))
                }
                pending = 0
                combo = 0
                active = nil
                airtime = 0
            }
        }
        let g = Int(((s - 18) / 16).rounded())
        if (0..<100).contains(g) && !collected.contains(g) {
            let (gx, gs) = Hill.gem(g)
            if abs(s - gs) < 1.35 && abs(x - gx) < 1.65 && y - Hill.ground(gx, gs) < 3 {
                collected.insert(g)
                score += 100
                gems += 1
                boost = min(1, boost + 0.11)
            }
        }
        if s >= Hill.finish {
            score += max(0, Int((90 - elapsed) * 35))
            best = max(score, best)
            phase = .finished
            active = nil
            queue = nil
            pending = 0
            boosting = false
        }
    }
}
