import Foundation

/// A four-connected flood identifies an editable island. Its directed edges
/// run with the filled pixel on the right, including around holes. At a
/// diagonal contact, turning right keeps the two islands separate.
struct TraceContours {
    private let width: Int, height: Int, stride: Int
    private let step: [Int]
    private let right: [Int]
    private var labels: [UInt8]
    private static let outside: UInt8 = 255

    init(width: Int, height: Int, labels: [UInt8]) {
        self.width = width
        self.height = height
        stride = width + 2
        step = [1, stride, -1, -stride]
        right = [0, -1, -stride - 1, -stride]
        self.labels = labels
        for i in 0..<stride {
            self.labels[i] = Self.outside
            self.labels[(height + 1) * stride + i] = Self.outside
        }
        for row in 1...height {
            self.labels[row * stride] = Self.outside
            self.labels[row * stride + width + 1] = Self.outside
        }
    }

    private func collect(_ first: Int, visited: inout [Bool], into queue: inout [Int]) throws {
        let color = labels[first]
        visited[first] = true
        queue.removeAll(keepingCapacity: true)
        queue.append(first)
        var cursor = 0
        while cursor < queue.count {
            if cursor % 4096 == 0 { try Task.checkCancellation() }
            let pixel = queue[cursor]
            cursor += 1
            for offset in step {
                let other = pixel + offset
                if !visited[other], labels[other] == color {
                    queue.append(other)
                    visited[other] = true
                }
            }
        }
    }

    mutating func mergeSmallRegions(_ minimumArea: Int, preserveCutouts: Bool) throws {
        var visited = [Bool](repeating: false, count: labels.count)
        var queue = [Int]()
        var neighbors = [Int](repeating: 0, count: 17)
        for y in 1...height {
            for i in (y * stride + 1)...(y * stride + width) where !visited[i] {
                let label = labels[i]
                if label == 0 && preserveCutouts { continue }
                try collect(i, visited: &visited, into: &queue)
                guard queue.count < minimumArea else { continue }
                for index in neighbors.indices { neighbors[index] = 0 }
                var edge = false
                for pixel in queue {
                    for offset in step {
                        let next = labels[pixel + offset]
                        if next == Self.outside { edge = true }
                        else if next != label { neighbors[Int(next)] += 1 }
                    }
                }
                if label == 0 && edge { continue }
                // The longest shared edge wins. Stable index order resolves ties.
                guard let target = neighbors.indices.max(by: { neighbors[$0] < neighbors[$1] }),
                      neighbors[target] > 0 else { continue }
                for pixel in queue { labels[pixel] = UInt8(target) }
            }
        }
    }

    func paths(palette: [UInt32], smoothing: Double, progress: (Double) -> Void) throws -> [VectorPath] {
        var visited = [Bool](repeating: false, count: labels.count)
        var drawn = visited
        var queue = [Int]()
        var paths = [VectorPath]()
        var allowance = VectorImage.commandLimit
        var remaining = 524_288
        for y in 1...height {
            if y % 32 == 0 {
                try Task.checkCancellation()
                progress(0.5 + 0.49 * Double(y) / Double(height))
            }
            for i in (y * stride + 1)...(y * stride + width) where !visited[i] && labels[i] != 0 {
                guard paths.count < VectorImage.pathLimit else { throw TraceFailure.detail }
                try collect(i, visited: &visited, into: &queue)
                let label = labels[i]
                var commands = [VectorCommand]()
                // Every nonempty closed contour has at least one eastbound edge.
                for pixel in queue where !drawn[pixel] && labels[pixel - stride] != label {
                    let corners = try outline(start: pixel, drawn: &drawn, remaining: &remaining)
                    let subpath = try TraceCurve.commands(corners, smoothing: smoothing)
                    guard subpath.count <= allowance else { throw TraceFailure.detail }
                    allowance -= subpath.count
                    commands += subpath
                }
                paths.append(VectorPath(fill: palette[Int(label) - 1], commands: commands))
            }
        }
        return paths
    }

    private func outline(start: Int, drawn: inout [Bool], remaining: inout Int) throws -> [TraceCurve.Corner] {
        let fill = labels[start]
        var vertex = start
        var direction = 0
        var corners = [TraceCurve.Corner]()
        repeat {
            if remaining % 4096 == 0 { try Task.checkCancellation() }
            guard remaining > 0, corners.count < 131_072 else { throw TraceFailure.detail }
            remaining -= 1
            if direction == 0 { drawn[vertex] = true }
            vertex += step[direction]
            let next: Int
            if labels[vertex + right[direction]] != fill { next = (direction + 1) % 4 }
            else if labels[vertex + right[(direction + 3) % 4]] == fill { next = (direction + 3) % 4 }
            else { next = direction }

            // Pin junctions even on a straight line. Adjacent colored paths
            // can then simplify the exact same chain in opposite directions.
            let a = labels[vertex], b = labels[vertex - 1]
            let c = labels[vertex - stride - 1], d = labels[vertex - stride]
            let changes = (a == b ? 0 : 1) + (b == c ? 0 : 1) + (c == d ? 0 : 1) + (d == a ? 0 : 1)
            if next != direction || changes >= 3 {
                let point = SIMD2(Double(vertex % stride - 1), Double(vertex / stride - 1))
                let border = a == Self.outside || b == Self.outside || c == Self.outside || d == Self.outside
                corners.append(TraceCurve.Corner(point: point, pinned: changes >= 3 || border))
            }
            direction = next
        } while vertex != start || direction != 0
        return corners
    }
}
