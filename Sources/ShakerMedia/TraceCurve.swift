import Foundation

enum TraceCurve {
    typealias Point = SIMD2<Double>

    struct Corner {
        let point: Point
        let pinned: Bool
    }

    private static func squared(_ p: Point) -> Double { p.x * p.x + p.y * p.y }
    private static func dot(_ p: Point, _ q: Point) -> Double { p.x * q.x + p.y * q.y }
    private static func before(_ p: Point, _ q: Point) -> Bool {
        p.y == q.y ? p.x < q.x : p.y < q.y
    }

    /// Keep junctions and long square corners fixed. Move staircase corners a
    /// fraction of a pixel toward both neighbors before fitting the outline.
    private static func filtered(_ ring: [Corner], amount: Double) -> [Corner] {
        let n = ring.count
        return ring.indices.map { i in
            let point = ring[i].point
            let u = ring[(i + n - 1) % n].point - point
            let v = ring[(i + 1) % n].point - point
            let a = abs(u.x) + abs(u.y), b = abs(v.x) + abs(v.y)
            let joint = a == 1 && ring[(i + n - 1) % n].pinned || b == 1 && ring[(i + 1) % n].pinned
            if ring[i].pinned || joint || (a >= 3 && b >= 3) { return Corner(point: point, pinned: true) }
            // Don't tilt a long straight line when a short step ends it.
            let shift = u / a * min(1, 3 / b) + v / b * min(1, 3 / a)
            return Corner(point: point + shift * min(0.45, amount * 0.75), pinned: false)
        }
    }

    /// Split a closed ring at pinned corners. A smooth ring needs two anchors
    /// too, selected by location so traversal direction does not change the fit.
    private static func simplify(_ ring: [Corner], tolerance: Double) throws -> [Corner] {
        let n = ring.count
        var cuts = ring.indices.filter { ring[$0].pinned }
        if cuts.isEmpty {
            var first = 0
            for i in 1..<n where before(ring[i].point, ring[first].point) { first = i }
            cuts.append(first)
        }
        if cuts.count == 1 {
            let anchor = ring[cuts[0]].point
            var far = 0, distance = -1.0
            for i in ring.indices {
                let d = squared(ring[i].point - anchor)
                if d > distance || (d == distance && before(ring[i].point, ring[far].point)) {
                    far = i
                    distance = d
                }
            }
            cuts.append(far)
            cuts.sort()
        }
        var keep = ring.map(\.pinned)
        var stack = [(Int, Int, Int)]()
        for i in cuts.indices {
            keep[cuts[i]] = true
            stack.append((cuts[i], i + 1 == cuts.count ? cuts[0] + n : cuts[i + 1], 0))
        }
        var inspected = 0
        while let (start, end, depth) = stack.popLast() {
            if start + 1 >= end { continue }
            // Bound work on adversarial zigzags rather than recursing on the
            // process stack. Unresolved spans retain their original corners.
            if depth == 24 {
                for i in (start + 1)..<end { keep[i % n] = true }
                continue
            }
            var a = ring[start % n].point, b = ring[end % n].point
            if before(b, a) { swap(&a, &b) }
            let segment = b - a, length = squared(segment)
            var error = tolerance * tolerance
            var split: Int?
            for i in (start + 1)..<end {
                inspected += 1
                if inspected % 4096 == 0 { try Task.checkCancellation() }
                let p = ring[i % n].point
                let t = length > 0 ? max(0, min(1, dot(p - a, segment) / length)) : 0
                let residual = squared(p - (a + segment * t))
                if residual > error || (residual == error && split.map { before(p, ring[$0 % n].point) } == true) {
                    split = i
                    error = residual
                }
            }
            if let split {
                keep[split % n] = true
                stack.append((start, split, depth + 1))
                stack.append((split, end, depth + 1))
            }
        }
        return ring.indices.compactMap { keep[$0] ? ring[$0] : nil }
    }

    /// Fractional coordinates use a fine binary grid for stable Swift literals.
    private static func quantized(_ p: Point) -> Point {
        Point((p.x * 64).rounded() / 64, (p.y * 64).rounded() / 64)
    }

    static func commands(_ corners: [Corner], smoothing: Double) throws -> [VectorCommand] {
        guard corners.count >= 4 else { throw TraceFailure.vector }
        if smoothing == 0 || (corners.count == 4 && !corners.contains(where: \.pinned)) {
            return try polygon(corners)
        }
        let ring = try simplify(filtered(corners, amount: smoothing), tolerance: smoothing * 1.25)
        guard ring.count >= 3 else { return try polygon(corners) }
        guard ring.count < VectorImage.commandLimit else { throw TraceFailure.detail }

        // Each quadratic ends tangent to the next straight section. Preserve
        // sharp turns on the simplified shape as well as the original pins.
        var commands = [VectorCommand]()
        let n = ring.count
        var last = Point.zero
        for i in ring.indices {
            let point = ring[i].point
            let u = ring[(i + n - 1) % n].point - point
            let v = ring[(i + 1) % n].point - point
            let a = squared(u).squareRoot(), b = squared(v).squareRoot()
            let turn = dot(u, v)
            let entry: Point, exit: Point
            if ring[i].pinned || turn >= 0 || a == 0 || b == 0 {
                entry = quantized(point)
                exit = entry
            } else {
                // Trim equal lengths from each side and bound the deviation
                // at the middle of the quadratic. Two long lines meeting at
                // a junction must not turn into a sweeping curve.
                let sine = max(0, (1 + turn / (a * b)) / 2).squareRoot()
                let trim = min(min(a, b) * min(0.5, smoothing), smoothing * 1.25 / max(sine, 0.001))
                entry = quantized(point + u * (trim / a))
                exit = quantized(point + v * (trim / b))
            }
            if i == 0 { commands.append(.move(entry.x, entry.y)) }
            else if last != entry { commands.append(.line(entry.x, entry.y)) }
            if entry != exit {
                let control = quantized(point)
                commands.append(.quad(control.x, control.y, exit.x, exit.y))
            }
            last = exit
        }
        commands.append(.close)
        return commands.count >= 4 ? commands : try polygon(corners)
    }

    private static func polygon(_ ring: [Corner]) throws -> [VectorCommand] {
        guard ring.count < VectorImage.commandLimit else { throw TraceFailure.detail }
        let p = ring[0].point
        var commands: [VectorCommand] = [.move(p.x, p.y)]
        commands += ring.dropFirst().map { .line($0.point.x, $0.point.y) }
        commands.append(.close)
        return commands
    }
}
