import Foundation
import ShakerGeometry
import ShakerScene

struct CollisionShape: Sendable {
    var radius: Float
    var tip: (offset: Vector3, radius: Float)?
    var points: [Vector3] = []
    var faces: [UInt32] = []
    var half: Vector3

    init(node: Node, mesh: Mesh, bounds: Bounds) throws {
        let scale = node.transform.scale
        let magnitude = Vector3(abs(scale.x), abs(scale.y), abs(scale.z))
        half = magnitude * bounds.size / 2
        radius = half.length
        let uniform = magnitude.x == magnitude.y && magnitude.y == magnitude.z
        if let fields = node.component(ContactSphere.type) {
            guard let r = fields["radius"], let x = fields["x"], let y = fields["y"], let z = fields["z"],
                fields == ContactSphere(radius: r, center: [x, y, z]).component, uniform
            else { throw SceneError.invalidComponent(node.id) }
            tip = ((Vector3(x, y, z) - bounds.center) * scale, r * magnitude.x)
        } else if case .sphere(let r, _, _) = node.geometry, uniform {
            tip = (-bounds.center * scale, r * magnitude.x)
        }
        if let tip {
            radius = max(radius, tip.offset.length + tip.radius)
        } else {
            points = mesh.vertices.map { ($0.position - bounds.center) * scale }
            faces = mesh.indices
        }
    }
}

private struct Pair {
    var a: Int
    var b: Int
    var contact: Contact
}

private func contact(_ a: Body, _ b: Body, _ endA: Body, _ endB: Body) -> Contact? {
    guard let tip = a.collision.tip else { return boundsContact(a, b, endA, endB) }
    let initial = a.center + a.node.transform.rotation.rotate(tip.offset)
    let final = endA.center + endA.node.transform.rotation.rotate(tip.offset)
    let worldToLocal = b.node.transform.rotation.inverse
    let p = worldToLocal.rotate(initial - b.center)
    let q = endB.node.transform.rotation.inverse.rotate(final - endB.center)
    var sweep = Sweep(start: p, travel: q - p, radius: tip.radius)
    if let sphere = b.collision.tip {
        sweep.ball(sphere.offset, sphere.radius)
    } else {
        let vertices = b.collision.points
        let faces = b.collision.faces
        for i in stride(from: 0, to: faces.count, by: 3) {
            sweep.triangle(vertices[Int(faces[i])], vertices[Int(faces[i + 1])], vertices[Int(faces[i + 2])])
        }
    }
    guard var hit = sweep.hit else { return nil }
    let spin = b.angularVelocity
    let rotation =
        Quaternion(axis: spin, radians: spin.length * PhysicsWorld.timeStep * hit.time) * b.node.transform.rotation
    hit.normal = rotation.rotate(hit.normal)
    hit.point = b.center + (endB.center - b.center) * hit.time + rotation.rotate(hit.point)
    return hit
}

private func resolve(_ c: Contact, _ previousA: Body, _ previousB: Body, _ a: inout Body, _ b: inout Body)
    -> [Impact]
{
    let ra = c.point - previousA.center - (a.center - previousA.center) * c.time
    let rb = c.point - previousB.center - (b.center - previousB.center) * c.time
    let relative = a.velocity + cross(a.angularVelocity, ra) - b.velocity - cross(b.angularVelocity, rb)
    let n = c.normal
    let approach = -dot(n, relative)
    guard approach > 0 else { return [] }
    let inverse = a.inverseEffectiveMass(ra, n) + b.inverseEffectiveMass(rb, n)
    let energy = approach * approach / (2 * inverse)
    let magnitude = (1 + min(a.bounce, b.bounce)) * approach / inverse
    var impulse = n * magnitude
    a.impulse(impulse, arm: ra)
    b.impulse(-impulse, arm: rb)
    let sliding = a.velocity + cross(a.angularVelocity, ra) - b.velocity - cross(b.angularVelocity, rb)
    let tangent = sliding - n * dot(n, sliding)
    if tangent.lengthSquared > 1e-12 {
        let t = tangent.normalized()
        let limit = magnitude * (a.friction * b.friction).squareRoot()
        let drag =
            -t * min(limit, tangent.length / (a.inverseEffectiveMass(ra, t) + b.inverseEffectiveMass(rb, t)))
        a.impulse(drag, arm: ra)
        b.impulse(-drag, arm: rb)
        impulse += drag
    }
    // Advance the unused fraction of the step with the outgoing momentum.
    let correction = impulse * ((1 - c.time) * PhysicsWorld.timeStep) + n * (c.depth / (1 / a.mass + 1 / b.mass))
    a.center += correction / a.mass
    b.center -= correction / b.mass
    a.node.transform.position = a.center - a.node.transform.rotation.rotate(a.origin)
    b.node.transform.position = b.center - b.node.transform.rotation.rotate(b.origin)
    a.anchor = nil
    b.anchor = nil
    a.quietTicks = 0
    b.quietTicks = 0
    func impact(_ body: Body, _ other: Body, _ normal: Vector3) -> Impact {
        Impact(
            body: body.node.id, surface: other.node.id, point: c.point, normal: normal, velocity: body.velocity,
            angularVelocity: body.angularVelocity, mass: body.mass, energy: energy)
    }
    return [impact(a, b, n), impact(b, a, -n)]
}

func collide(from start: [Body], to end: inout [Body], contacts: inout [Int: [Impact]]) throws {
    guard end.count > 1 else { return }
    // Sweep and prune on X. Bounding spheres include any off-center tip
    // even as the body turns between the two endpoint poses.
    func low(_ i: Int, _ k: Int) -> Float { min(start[i].center[k], end[i].center[k]) - start[i].collision.radius }
    func high(_ i: Int, _ k: Int) -> Float {
        max(start[i].center[k], end[i].center[k]) + start[i].collision.radius
    }
    let order = start.indices.sorted { low($0, 0) < low($1, 0) }
    var pairs: [Pair] = []
    var budget = 1_000_000
    for (index, i) in order.enumerated() {
        for j in order.dropFirst(index + 1) {
            if low(j, 0) > high(i, 0) { break }
            budget -= 1
            guard budget >= 0 else { throw SceneError.budgetExceeded }
            if let family = start[i].family, family == start[j].family { continue }
            if end[i].resting && end[j].resting { continue }
            if low(i, 1) > high(j, 1) || low(j, 1) > high(i, 1) || low(i, 2) > high(j, 2) || low(j, 2) > high(i, 2)
            {
                continue
            }
            let (a, b) = start[i].collision.tip != nil ? (i, j) : (j, i)
            if let hit = contact(start[a], start[b], end[a], end[b]) {
                pairs.append(Pair(a: a, b: b, contact: hit))
            }
        }
    }
    // Once an impulse has changed a trajectory its remaining swept pairs
    // are stale. Defer further contacts on that body to the next step.
    var used = Set<Int>()
    for pair in pairs.sorted(by: { $0.contact.time < $1.contact.time }) {
        let i = pair.a
        let j = pair.b
        if used.contains(i) || used.contains(j) { continue }
        var a = end[i]
        var b = end[j]
        let events = resolve(pair.contact, start[i], start[j], &a, &b)
        guard events.count == 2 else { continue }
        used.insert(i)
        used.insert(j)
        end[i] = a
        end[j] = b
        contacts[i, default: []].append(events[0])
        contacts[j, default: []].append(events[1])
    }
}

// General moving meshes use oriented bounds. Test all six face normals
// and nine edge axes, intersecting the time intervals of overlap.
private struct Box {
    var axes: [Vector3]
    let half: Vector3

    init(_ body: Body) {
        let q = body.node.transform.rotation
        axes = [q.rotate([1, 0, 0]), q.rotate([0, 1, 0]), q.rotate([0, 0, 1])]
        half = body.collision.half
    }
    func extent(_ n: Vector3) -> Float {
        abs(dot(n, axes[0])) * half.x + abs(dot(n, axes[1])) * half.y + abs(dot(n, axes[2])) * half.z
    }
    func closest(_ p: Vector3) -> Vector3 {
        var q = Vector3.zero
        for k in 0..<3 { q += axes[k] * min(half[k], max(-half[k], dot(axes[k], p))) }
        return q
    }
}

private func boundsContact(_ a: Body, _ b: Body, _ endA: Body, _ endB: Body) -> Contact? {
    let x = Box(a)
    let y = Box(b)
    let start = a.center - b.center
    let delta = (endA.center - endB.center) - start
    var first: Float = -.infinity
    var last: Float = 1
    var normal = Vector3.zero
    var minimum = Float.infinity
    var shallow = Vector3.zero
    var axes = x.axes + y.axes
    for u in x.axes {
        for v in y.axes {
            let n = cross(u, v)
            if n.lengthSquared > 1e-10 { axes.append(n.normalized()) }
        }
    }
    for n in axes {
        let r = x.extent(n) + y.extent(n)
        let gap = dot(start, n)
        let speed = dot(delta, n)
        if r - abs(gap) < minimum {
            minimum = r - abs(gap)
            shallow = gap >= 0 ? n : -n
        }
        if abs(speed) < 1e-10 {
            if abs(gap) > r { return nil }
            continue
        }
        let t1 = (-r - gap) / speed
        let t2 = (r - gap) / speed
        if min(t1, t2) > first {
            first = min(t1, t2)
            normal = speed > 0 ? -n : n
        }
        last = min(last, max(t1, t2))
        if last < first || last < 0 { return nil }
    }
    if first < 0 { normal = shallow }
    let t = max(first, 0)
    let u = a.center + (endA.center - a.center) * t
    let v = b.center + (endB.center - b.center) * t
    // Alternating projections find a point on or close to both surfaces.
    var p = (u + v) / 2
    for _ in 0..<6 {
        p = u + x.closest(p - u)
        p = v + y.closest(p - v)
    }
    return Contact(time: t, normal: normal, point: p, depth: max(0, minimum))
}
