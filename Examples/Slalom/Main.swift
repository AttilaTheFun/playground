// Slalom • drag left and right to ski through the flags.
// Try a wider gate or a faster descent, then press Run.
func gateWidth() -> Float { return 92 }
func downhillSpeed() -> Float { return 178 }

// The player retains these eight numbers across compatible edits.
struct Run {
    var phase: Float    // 0 ready, 1 skiing, 2 missed
    var score: Float
    var x: Float
    var speed: Float
    var distance: Float
    var gate: Float
    var time: Float
    var flash: Float
}

func shakerV1() -> Float { 1 }

func limit(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
    if x < lo { return lo }
    if x > hi { return hi }
    return x
}

func wrap(_ x: Float, _ period: Float) -> Float {
    var value: Float = x
    while value >= period { value -= period }
    return value
}

func center(_ gate: Float) -> Float {
    let index: Float = wrap(gate, 6)
    if index < 1 { return 180 }
    if index < 2 { return 258 }
    if index < 3 { return 146 }
    if index < 4 { return 95 }
    if index < 5 { return 203 }
    return 266
}

func step(_ s: Run, _ dt: Float, _ pointer: Float, _ pressed: Float) -> Run {
    var next: Run = s
    next.time += dt
    if s.phase != 1 {
        if pressed == 2 { return Run(phase: 1, score: 0, x: 180, speed: 0, distance: 0, gate: 0, time: 0, flash: 0) }
        if s.phase == 0 { next.x = 180 }
        return next
    }
    var steering: Float = 0
    if pressed > 0 { steering = limit((pointer - s.x) * 8, -340, 340) }
    next.speed += (steering - s.speed) * dt * 11
    next.x = limit(s.x + next.speed * dt, 25, 335)
    next.flash = limit(s.flash - dt * 4, 0, 1)
    let pace: Float = downhillSpeed() + limit(s.score * 6, 0, 182)
    next.distance += pace * dt
    if next.distance >= 224 {
        let miss: Float = next.x - center(s.gate)
        if miss * miss > gateWidth() * gateWidth() * 0.25 {
            next.phase = 2
            return next
        }
        next.distance -= 224
        next.gate += 1
        next.score += 1
        next.flash = 1
    }
    return next
}

// Shaker draws these shapes in order on a 360 by 600 canvas.
struct Mark {
    let kind: Float
    let ink: Float
    let x: Float
    let y: Float
    let a: Float
    let b: Float
    let c: Float
    let d: Float
}

func box(_ color: Float, _ x: Float, _ y: Float, _ w: Float, _ h: Float) -> Mark {
    return Mark(kind: 1, ink: color, x: x, y: y, a: w, b: h, c: 0, d: 0)
}

func oval(_ color: Float, _ x: Float, _ y: Float, _ w: Float, _ h: Float) -> Mark {
    return Mark(kind: 2, ink: color, x: x, y: y, a: w, b: h, c: 0, d: 0)
}

func tri(_ color: Float, _ x: Float, _ y: Float, _ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Mark {
    return Mark(kind: 3, ink: color, x: x, y: y, a: a, b: b, c: c, d: d)
}

func draw(_ s: Run, _ i: Float) -> Mark {
    if i == 0 { return box(0xFFAD83, 0, 0, 360, 600) }
    if i == 1 { return oval(0xFFF1A1, 246, 95, 47, 47) }
    if i == 2 { return box(0xFFBC94, 0, 110, 360, 4) }
    if i == 3 { return box(0xFFC49F, 0, 120, 360, 6) }
    if i == 4 { return tri(0xB78791, -90, 170, 35, 88, 180, 179) }
    if i == 5 { return tri(0x805981, 54, 178, 145, 67, 265, 164) }
    if i == 6 { return tri(0xFFDFD4, 145, 67, 127, 116, 232, 161) }
    if i == 7 { return tri(0xFFF1DA, 112, 108, 145, 67, 131, 99) }
    if i == 8 { return tri(0x614978, 186, 167, 328, 81, 425, 162) }
    if i == 9 { return tri(0xFFE4CF, 328, 81, 363, 110, 385, 176) }
    if i == 10 { return tri(0x463D68, -8, 92, 153, 162, -8, 196) }
    if i == 11 { return box(0xAFAFDF, 0, 158, 360, 442) }
    if i == 12 { return tri(0xD7E3FF, 143, 158, 224, 158, 600, 750) }
    if i == 13 { return tri(0xD7E3FF, 144, 158, -190, 760, 615, 760) }
    if i == 14 { return tri(0xF2F4FF, 173, 158, -124, 600, 491, 600) }
    if i < 95 {
        let j: Float = i - 15
        let n: Float = (j - wrap(j, 2)) * 0.5
        let z: Float = wrap(n * 119 + s.distance + wrap(s.gate, 2) * 224, 448)
        let side: Float = wrap(n, 2) * 2 - 1
        let x: Float = 180 + side * (26 + z * 0.53 + wrap(n * 37, 57))
        let y: Float = 158 + z
        let r: Float = 4 + z * 0.065
        if j == n * 2 { return tri(0x414376, x - r, y, x, y - r * 3, x + r, y) }
        return tri(0x7873A0, x, y - r * 3, x + r, y, x, y - r * 0.4)
    }
    if i < 119 {
        let j: Float = i - 95
        let z: Float = wrap(j * 85 + s.distance + wrap(s.gate, 2) * 224, 448)
        let x: Float = 180 + (wrap(j * 53, 159) - 80) * (0.25 + z * 0.004)
        return box(0xC3CCEF, x, 160 + z, 1, 2 + z * 0.024)
    }
    if i < 143 {
        let k: Float = i - 119
        let row: Float = (k - wrap(k, 8)) / 8
        let gate: Float = s.gate + row - 1
        let y: Float = 222 + s.distance - (row - 1) * 224
        if y < 158 || gate < 0 { return box(0, 0, 0, 0, 0) }
        let side: Float = (wrap(k, 8) - wrap(k, 4)) * 0.5 - 1
        let scale: Float = limit((y - 155) / 291, 0.18, 1.2)
        let x: Float = 180 + (center(gate) - 180 + side * gateWidth() * 0.5) * scale
        let part: Float = wrap(k, 4)
        if part == 0 { return oval(0xA8B6E5, x - 6 * scale, y, 10 * scale, 3 * scale) }
        if part == 1 { return box(0x382851, x - scale, y - 44 * scale, 2 * scale, 44 * scale) }
        if part == 2 { return tri(0xF43143, x, y - 44 * scale, x + side * 26 * scale, y - 36 * scale, x, y - 27 * scale) }
        return oval(0xFFF7CA, x, y - 44 * scale, 2.6 * scale, 2.6 * scale)
    }
    let x: Float = s.x
    let lean: Float = s.speed * 0.032
    let head: Float = x + lean
    if i == 143 { return oval(0xA1AFDA, x - 9, 446, 26, 6) }
    if i == 144 { return tri(0x354576, x - 14, 424, x - 6, 424, x - 9 + lean, 462) }
    if i == 145 { return tri(0x354576, x + 14, 424, x + 6, 424, x + 9 + lean, 462) }
    if i == 146 { return tri(0x16284B, head, 411, x - 14, 444, x + 14, 444) }
    if i == 147 { return oval(0xFC492A, head, 421, 16, 14) }
    if i == 148 { return oval(0x283357, head - 18, 426, 5, 5) }
    if i == 149 { return oval(0x283357, head + 18, 426, 5, 5) }
    if i == 150 { return oval(0x202646, head, 405, 12, 12) }
    if i == 151 { return oval(0x21D5E5, head, 408, 10, 4) }
    if i == 152 { return oval(0xD9FFFD, head + 4, 407, 3, 2) }
    if i == 153 { return oval(0xFF8B3E, head, 393, 4, 4) }
    if i == 154 { return oval(0xFFC852, x, 461, s.flash * 23, s.flash * 4) }
    return Mark(kind: 0, ink: 0, x: 0, y: 0, a: 0, b: 0, c: 0, d: 0)
}
