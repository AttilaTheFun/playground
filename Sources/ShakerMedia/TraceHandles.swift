public extension VectorCommand {
    /// End of a line or curve, or the first point of a contour.
    var point: SIMD2<Double>? {
        switch self {
        case .move(let x, let y), .line(let x, let y), .quad(_, _, let x, let y): [x, y]
        case .close: nil
        }
    }

    var controlPoint: SIMD2<Double>? {
        if case .quad(let x, let y, _, _) = self { return [x, y] }
        return nil
    }
}

/// An anchor or quadratic control point in a specific revision of a drawing.
public struct VectorHandle: Equatable, Sendable {
    public let path: Int
    public let command: Int
    public let control: Bool

    public init(path: Int, command: Int, control: Bool = false) {
        self.path = path
        self.command = command
        self.control = control
    }

    public func position(in image: VectorImage) -> SIMD2<Double>? {
        guard image.paths.indices.contains(path),
              image.paths[path].commands.indices.contains(command) else { return nil }
        let item = image.paths[path].commands[command]
        return control ? item.controlPoint : item.point
    }
}

public extension VectorImage {
    /// Hit test in image coordinates. Where contours meet, prefer the selected
    /// handle, then other handles on its path, then the frontmost path.
    func nearestHandle(to point: SIMD2<Double>, preferring selected: VectorHandle? = nil) -> VectorHandle? {
        var best: VectorHandle?
        var distance = Double.infinity
        func consider(_ handle: VectorHandle, _ position: SIMD2<Double>?) {
            guard let position else { return }
            let d = position - point
            let squared = d.x * d.x + d.y * d.y
            let visible = handle.path == selected?.path && best?.path != selected?.path
            if squared < distance || (squared == distance && (handle == selected || visible)) {
                best = handle
                distance = squared
            }
        }
        for p in paths.indices.reversed() {
            for (i, command) in paths[p].commands.enumerated() {
                consider(VectorHandle(path: p, command: i), command.point)
                consider(VectorHandle(path: p, command: i, control: true), command.controlPoint)
            }
        }
        return best
    }

    /// Change exactly one point. Keep both ends of an explicitly closed
    /// Bézier contour together when its last point repeats the starting move.
    func moving(_ handle: VectorHandle, to point: SIMD2<Double>) throws -> VectorImage {
        try validate()
        guard let old = handle.position(in: self),
              (0...Double(width)).contains(point.x), (0...Double(height)).contains(point.y)
        else { throw TraceFailure.vector }
        var commands = paths[handle.path].commands
        let i = handle.command
        func change(_ index: Int, control: Bool = false) {
            switch commands[index] {
            case .move: commands[index] = .move(point.x, point.y)
            case .line: commands[index] = .line(point.x, point.y)
            case .quad(let cx, let cy, let x, let y):
                commands[index] = control ? .quad(point.x, point.y, x, y) : .quad(cx, cy, point.x, point.y)
            case .close: break
            }
        }
        if !handle.control {
            if case .move = commands[i],
               let end = commands[i...].firstIndex(of: .close), end > i + 1, commands[end - 1].point == old {
                change(end - 1)
            } else if i + 1 < commands.count, commands[i + 1] == .close {
                let first = commands[..<i].lastIndex(of: .close).map { $0 + 1 } ?? 0
                if commands[first].point == old { change(first) }
            }
        }
        change(i, control: handle.control)
        var result = self
        result.paths[handle.path].commands = commands
        return result
    }
}
