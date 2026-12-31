import ShakerGeometry

/// The first ring marks a ballistic approach. The second sits outside
/// the unassisted arc. Steer or repel outward, then coast into the turn.
struct EclipseTrial: Codable, Equatable, Sendable {
    var near: TrialRing
    var far: TrialRing
    var outward: Vector3
    var impulse: Float = 0
    static let correction: Float = 0.5
    var ready: Bool { near.complete && !far.complete && impulse < Self.correction }

    init(from flight: Flight) {
        let hole = flight.planet(.eclipse)
        let step: Float = 1 / 32
        var point = flight.position
        var velocity = flight.velocity
        var field = flight.gravity(at: point)
        var closest = Float.infinity
        var near = TrialRing(center: point, normal: velocity.normalized(), radius: 1.55,
                             active: true, complete: false, tool: .repel)
        var far = near
        // A short, coarse forecast places the markers relative to this
        // particular takeoff. It never moves or steers the real pilot.
        for index in 1...144 {
            let time = step * Float(index)
            point += velocity * step + field * (0.5 * step * step)
            var next = Vector3.zero
            for world in flight.planets { next += world.acceleration(at: point - world.velocity * time) }
            velocity += (field + next) * (0.5 * step)
            field = next
            let distance = (point - hole.center).length
            if distance > 12.5 && distance < closest {
                near.center = point + [0, 0.72, 0]
                near.normal = velocity.normalized()
            }
            if distance > closest { break }
            closest = distance
            far.center = point
            far.normal = velocity.normalized()
        }
        outward = (far.center - hole.center).normalized()
        far.center += outward * 1.85 + Vector3(0, 0.72, 0)
        far.radius = 1.42
        far.active = false
        self.near = near
        self.far = far
    }

    func presentation(in flight: Flight) -> TrialPresentation {
        let hint: String
        if flight.actionLock && !far.complete { hint = "Release Repel for the outer ring" }
        else if !near.complete { hint = "Coast through the first ring" }
        else if ready { hint = dot(outward, flight.right) < 0 ? "Steer left or hold Repel" : "Steer right or hold Repel" }
        else if far.complete { hint = "Ride the curve toward home" }
        else { hint = "Release and coast through the outer ring" }
        return TrialPresentation(name: "Eclipse bend", hint: hint, tool: .repel, rings: [near, far],
                                 progress: min(1, max(0, impulse / Self.correction)), ready: ready)
    }

    /// Test the swept chest position, including high-speed crossings.
    mutating func advance(from before: Vector3, to after: Vector3) -> Bool {
        if !near.complete && near.crossed(from: before, to: after) {
            near.complete = true
            near.active = false
            far.active = true
        }
        if far.active && far.crossed(from: before, to: after) {
            far.complete = true
            far.active = false
        }
        let next = near.complete ? far : near
        return next.complete || dot(after - next.center, next.normal) < 0.5
    }
}

extension Flight {
    mutating func playBend(_ input: FlightInput, dt: Float) -> Bool {
        release()
        tool = .repel
        if input.action && countermelody?.bend?.near.complete == false { actionLock = true }
        if let bend = countermelody?.bend, bend.near.complete && !bend.far.complete && input.action && energy > 0 {
            let hole = planet(.eclipse)
            toolTarget = hole.center
            let radial = (position - hole.center).normalized()
            let sideways = radial - bend.near.normal * dot(radial, bend.near.normal)
            let direction = sideways.normalized(or: bend.outward)
            toolAcceleration = direction * (toolPower * 0.093)
            energy = max(0, energy - dt * 1.4)
        }
        return true
    }

    mutating func checkBend(from before: Vector3) {
        guard var bend = countermelody?.bend else { return }
        guard guided && bend.advance(from: before, to: position + up * 0.72) else {
            recover(.missedGate)
            return
        }
        countermelody?.bend = bend
        if bend.far.complete && goal == .meadow { finishTrial(.eclipse) }
    }
}
