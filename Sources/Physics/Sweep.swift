import Foundation
import ShakerGeometry
import ShakerScene

/// A local contact point on a body, for example the tip of a moving tool.
/// The application can keep its authored geometry for display and picking.
public struct ContactSphere: SystemModifier {
    public static let type = "Physics.ContactSphere"
    @SceneInput("radius", "Radius", 0.00001...1_000) public var radius: Float = 0.01
    @SceneInput("x", "Center X", -1_000...1_000) public var x: Float = 0
    @SceneInput("y", "Center Y", -1_000...1_000) public var y: Float = 0
    @SceneInput("z", "Center Z", -1_000...1_000) public var z: Float = 0

    public init(radius: Float, center: Vector3 = .zero) {
        self.radius = radius
        x = center.x
        y = center.y
        z = center.z
    }
    public var component: Component { Component(Self.type, [$radius, $x, $y, $z]) }
}

extension Model {
    public func contactSphere(radius: Float, at center: Vector3 = .zero) -> Node {
        system(ContactSphere(radius: radius, center: center))
    }
}

struct Contact {
    var time: Float
    var normal: Vector3
    var point: Vector3
    var depth: Float = 0
}

/// A point moving along a segment against a triangle inflated by radius.
/// The offset faces, three edge cylinders and three vertex balls together
/// cover all contacts, including a shot that crosses both walls in one step.
struct Sweep {
    let start: Vector3
    let travel: Vector3
    let radius: Float
    var hit: Contact?

    private mutating func record(_ t: Float, _ normal: Vector3, _ depth: Float = 0) {
        guard t >= 0, t <= 1, t < (hit?.time ?? 2), dot(normal, travel) < 0 else { return }
        hit = Contact(time: t, normal: normal, point: start + travel * t - normal * radius, depth: depth)
    }

    /// Entry time for the projected displacement. Form the small root as
    /// c/(b+sqrt(d)) to avoid cancellation very close to contact.
    private func entry(_ r: Vector3, _ v: Vector3, _ size: Float) -> Float? {
        let c = dot(r, r) - size * size
        if c <= 0 { return 0 }
        let b = -dot(r, v)
        guard b > 0 else { return nil }
        let d = b * b - dot(v, v) * c
        guard d >= 0 else { return nil }
        let t = c / (b + d.squareRoot())
        return t <= 1 ? t : nil
    }
    mutating func ball(_ center: Vector3, _ otherRadius: Float = 0) {
        let sum = radius + otherRadius
        let r = start - center
        guard let t = entry(r, travel, sum) else { return }
        let delta = r + travel * t
        record(t, delta.normalized(or: (-travel).normalized()), max(0, sum - delta.length))
    }

    private mutating func edge(_ a: Vector3, _ b: Vector3) {
        let line = b - a
        let len = line.lengthSquared
        guard len > 0 else { return }
        let u = dot(start - a, line) / len
        let v = dot(travel, line) / len
        guard let t = entry(start - a - line * u, travel - line * v, radius), t < (hit?.time ?? 2) else { return }
        let whereAlong = u + t * v
        guard whereAlong >= 0, whereAlong <= 1 else { return }
        let delta = start + travel * t - a - line * whereAlong
        record(t, delta.normalized(), max(0, radius - delta.length))
    }

    mutating func triangle(_ a: Vector3, _ b: Vector3, _ c: Vector3) {
        let n = cross(b - a, c - a).normalized()
        let distance = dot(n, start - a)
        let normal = distance >= 0 ? n : -n
        let speed = -dot(travel, normal)
        if speed > 0 {
            let t = max(0, (abs(distance) - radius) / speed)
            if t <= 1 && t < (hit?.time ?? 2) {
                let p = start + travel * t
                if dot(cross(b - a, p - a), n) >= 0 && dot(cross(c - b, p - b), n) >= 0
                    && dot(cross(a - c, p - c), n) >= 0
                {
                    record(t, normal, max(0, radius - abs(distance)))
                }
            }
        }
        edge(a, b)
        edge(b, c)
        edge(c, a)
        ball(a)
        ball(b)
        ball(c)
    }
}
