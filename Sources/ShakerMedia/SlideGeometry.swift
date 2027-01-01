import Foundation

public extension SlideElement {
    /// Where a point on the unrotated object lands on the slide. Positions
    /// are fractions of the box, so (1, 1) is the lower right resize handle.
    func point(u: Double, v: Double) -> (x: Double, y: Double) {
        let angle = rotation * .pi / 180
        let dx = (u - 0.5) * width, dy = (v - 0.5) * height
        return (x + width / 2 + cos(angle) * dx - sin(angle) * dy,
                y + height / 2 + sin(angle) * dx + cos(angle) * dy)
    }

    func contains(x px: Double, y py: Double, tolerance: Double = 0) -> Bool {
        let angle = rotation * .pi / 180
        let dx = px - (x + width / 2), dy = py - (y + height / 2)
        let u = cos(angle) * dx + sin(angle) * dy
        let v = -sin(angle) * dx + cos(angle) * dy
        let margin = max(0, tolerance) + (stroke != nil || kind == .line ? strokeWidth / 2 : 0)
        switch kind {
        case .line:
            let length2 = width * width + height * height
            guard length2 > 0 else { return false }
            let t = min(0.5, max(-0.5, (u * width + v * height) / length2))
            return hypot(u - t * width, v - t * height) <= margin
        case .ellipse:
            guard width > 0 && height > 0 else { return false }
            return hypot(u / (width / 2 + margin), v / (height / 2 + margin)) <= 1
        default:
            return abs(u) <= width / 2 + margin && abs(v) <= height / 2 + margin
        }
    }

    /// Resize in local axes, preserving the opposite corner in slide space.
    func resized(dx: Double, dy: Double) -> Self {
        let angle = rotation * .pi / 180
        let anchor = point(u: 0, v: 0)
        var next = self
        let minimum = kind == .line ? 0.0 : 1.0
        next.width = min(65_536, max(minimum, width + cos(angle) * dx + sin(angle) * dy))
        next.height = min(65_536, max(minimum, height - sin(angle) * dx + cos(angle) * dy))
        if next.width + next.height == 0 { return self }
        let moved = next.point(u: 0, v: 0)
        next.x += anchor.x - moved.x
        next.y += anchor.y - moved.y
        return next
    }
}
