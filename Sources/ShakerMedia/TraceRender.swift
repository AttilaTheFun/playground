import Foundation

extension VectorImage {
    struct Outline {
        let path: Int
        let points: [SIMD2<Double>]
    }

    /// Shared flattening for the rasterizer and the CAD export. The maximum
    /// deviation from each quadratic is bounded by its second difference.
    func outlines() throws -> [Outline] {
        try validate()
        var result = [Outline]()
        var contour = [SIMD2<Double>]()
        var budget = 131_072
        for (index, path) in paths.enumerated() {
            try Task.checkCancellation()
            for command in path.commands {
                switch command {
                case .move(let x, let y), .line(let x, let y):
                    contour.append([x, y])
                    budget -= 1
                case .quad(let cx, let cy, let x, let y):
                    guard let p = contour.last else { throw TraceFailure.vector }
                    let c = SIMD2(cx, cy), q = SIMD2(x, y)
                    let change = p - c * 2 + q
                    let steps = max(1, Int((4 * max(abs(change.x), abs(change.y))).squareRoot().rounded(.up)))
                    budget -= steps
                    for i in 1..<steps {
                        let t = Double(i) / Double(steps), s = 1 - t
                        contour.append(p * (s * s) + c * (2 * s * t) + q * (t * t))
                    }
                    contour.append(q)
                case .close:
                    if contour.last == contour.first { contour.removeLast() }
                    if contour.count >= 3 { result.append(Outline(path: index, points: contour)) }
                    contour = []
                }
                guard budget >= 0 else { throw TraceFailure.detail }
            }
        }
        return result
    }

    private struct Event: Comparable {
        let path: Int
        let column: Int
        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.path != rhs.path ? lhs.path < rhs.path : lhs.column < rhs.column
        }
    }

    /// Composite the vector over the supplied RGB background. Pixels outside
    /// the paths remain transparent in the original drawing and SVG.
    public func render(background: UInt32 = 0xFFFFFF) throws -> RGBImage {
        guard background <= 0xFFFFFF else { throw TraceFailure.vector }
        let curves = try outlines()
        let scale = 4
        let columns = width * scale
        var rows = [[Event]](repeating: [], count: height * scale)
        var budget = 1_048_576
        // Sample at cell centers. Include each lower endpoint and exclude each
        // upper endpoint, including where two colors traverse the same edge.
        func start(_ v: Double, limit: Int) -> Int {
            max(0, min(limit, Int((v * Double(scale) - 0.5).rounded(.up))))
        }
        for curve in curves {
            try Task.checkCancellation()
            var last = curve.points[curve.points.count - 1]
            for next in curve.points {
                let (a, b) = last.y < next.y ? (last, next) : (next, last)
                last = next
                let first = start(a.y, limit: rows.count), end = start(b.y, limit: rows.count)
                if first == end { continue }
                budget -= end - first
                guard budget >= 0 else { throw TraceFailure.detail }
                for row in first..<end {
                    let y = (Double(row) + 0.5) / Double(scale)
                    let x = a.x + (b.x - a.x) * ((y - a.y) / (b.y - a.y))
                    rows[row].append(Event(path: curve.path, column: start(x, limit: columns)))
                }
            }
        }

        // Accumulate one row at a time so antialiasing doesn't allocate a
        // whole supersampled canvas. Count overdraw separately from edges.
        var paint = 64 * 786_432
        var pixels = [UInt8](repeating: 0, count: width * height * 3)
        var samples = [UInt32](repeating: background, count: columns * scale)
        for y in 0..<height {
            try Task.checkCancellation()
            samples.withUnsafeMutableBufferPointer { $0.update(repeating: background) }
            for row in 0..<scale {
                let index = y * scale + row
                rows[index].sort()
                let events = rows[index]
                guard events.count.isMultiple(of: 2) else { throw TraceFailure.vector }
                for i in stride(from: 0, to: events.count, by: 2) {
                    let a = events[i], b = events[i + 1]
                    guard a.path == b.path else { throw TraceFailure.vector }
                    paint -= b.column - a.column
                    guard paint >= 0 else { throw TraceFailure.detail }
                    let offset = row * columns
                    let color = paths[a.path].fill
                    for j in a.column..<b.column { samples[offset + j] = color }
                }
            }

            let count = scale * scale
            for x in 0..<width {
                var red = count / 2, green = count / 2, blue = count / 2
                for row in 0..<scale {
                    let start = row * columns + x * scale
                    for i in start..<(start + scale) {
                        let c = samples[i]
                        red += Int(c >> 16)
                        green += Int((c >> 8) & 255)
                        blue += Int(c & 255)
                    }
                }
                let i = (y * width + x) * 3
                pixels[i] = UInt8(red / count)
                pixels[i + 1] = UInt8(green / count)
                pixels[i + 2] = UInt8(blue / count)
            }
        }
        return try RGBImage(width: width, height: height, pixels: pixels)
    }
}
