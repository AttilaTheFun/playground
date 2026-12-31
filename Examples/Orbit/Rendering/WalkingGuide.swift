import Foundation
import ShakerGeometry
import ShakerScene

/// A fold of paper above the courier. The direction is expressed in
/// stick coordinates, even while the camera swings past a wall or the
/// traveler is recovering from inverted gravity.
struct WalkingGuide {
    let stick: SIMD2<Float>
    let center, nose, wing, lift: Vector3
    let paper, shadow, edge: Vector3

    /// Keep the idle stick's gold fleck steady until the bearing moves
    /// by about its own width (eight degrees on the rim).
    static func firstWalkBearing(_ flight: Flight, keeping previous: SIMD2<Float>?) -> SIMD2<Float>? {
        guard flight.firstWalk, let next = bearing(flight) else { return nil }
        if let previous, previous.x * next.x + previous.y * next.y > 0.99 { return previous }
        return next
    }

    /// A chance encounter gets only a pair of rose tracks at the feet.
    /// Save the paper guide for players who have actually joined a trail.
    static func nearbyOvertone(_ f: Flight) -> Vector3? {
        guard f.objective == .returnToPad, let id = f.ground, f.secretProximity > 0.45 else { return nil }
        return f.secretLocation(id)
    }

    // Listen can pick a spark inside the arch while the pilot is outside.
    // Route the arrow around the nearer end of the wall. Keep the original
    // spark for trail progress and for the recorded flight's automatic look.
    private static func emberDetour(_ f: Flight) -> Vector3? {
        guard f.ground == .ember, f.trail?.planet == .ember else { return nil }
        let body = f.planet(.ember)
        let inverse = body.rotation.inverse
        let here = EmberStrip(point: inverse.rotate(f.position - body.center))
        let target = EmberStrip(point: inverse.rotate(f.objectiveTarget - body.center))
        // Clear the corner by half a stride before turning across the mouth.
        let margin: Float = 0.13
        guard abs(here.x) > FlightArch.inside, abs(target.x) < FlightArch.inside,
              here.angle > FlightArch.entrance - 3 * margin,
              here.angle < FlightArch.exit + 3 * margin else { return nil }
        let front = here.angle < (FlightArch.entrance + FlightArch.exit) * 0.5
        if here.angle > FlightArch.entrance - margin, here.angle < FlightArch.exit + margin,
           abs(here.x) >= FlightArch.outside - 0.1 {
            return body.rotation.rotate(EmberStrip.along(here.angle)) * (front ? -1 : 1)
        }
        let mouth = front ? FlightArch.entrance - 2 * margin : FlightArch.exit + 2 * margin
        return body.center + body.rotation.rotate(EmberStrip.outward(mouth)) * body.radius - f.position
    }

    static func bearing(_ f: Flight) -> SIMD2<Float>? {
        bearing(f, detour: emberDetour(f))
    }

    private static func bearing(_ f: Flight, detour: Vector3?) -> SIMD2<Float>? {
        guard let id = f.ground else { return nil }
        let trail = (id == .meadow || id == .ember) && f.trail?.planet == id
        guard f.countermelody == nil || trail else { return nil }
        switch f.objective {
        case .returnToPad where nearbyOvertone(f) != nil: return nil
        case .beacon, .home, .cave, .ceiling, .returnToPad, .overtone: break
        default: return nil
        }
        let n = f.normal
        var goal = detour ?? (f.objectiveTarget - f.position)
        var ahead = Quaternion(from: f.up, to: n).rotate(f.forward)
        // The spark trail already winds through both doors of the arch.
        if id == .ember && f.trail == nil {
            let body = f.planet(id)
            if let ride = f.strip {
                let arc = (EmberStrip.bell - ride.angle) * ride.radius
                goal = body.rotation.rotate(EmberStrip.along(ride.angle) * arc - Vector3(ride.x, 0, 0))
                ahead = (f.forward - n * dot(f.forward, n)).normalized(or: ahead)
            } else {
                // Leave by the pole-side mouth. A straight line to the
                // summit can drive the traveler into one of the jambs.
                let here = EmberStrip(point: body.rotation.inverse.rotate(f.position - body.center))
                let approaching = f.objective == .cave && here.angle < EmberStrip.entrance
                    && abs(here.x) <= FlightArch.inside
                if !approaching && here.angle > FlightArch.entrance - 0.13 {
                    let x = abs(here.x)
                    let middle = (FlightArch.inside + FlightArch.outside) * 0.5
                    let shoulder = (FlightArch.outside + 0.55) * (here.x < 0 ? -1 : 1)
                    let lane: Float = x < middle ? 0 : shoulder
                    var step: Float = 3.2
                    if here.angle >= FlightArch.exit - 0.01,
                       x > FlightArch.inside - 0.28, x < FlightArch.outside + 0.28 {
                        // From the far side, go around the end of the wall
                        // before pointing back through the opening.
                        step = max(0, min(step, (here.angle - FlightArch.exit - 0.08) * here.radius))
                    }
                    let across = Vector3(lane - here.x, 0, 0)
                    goal = body.rotation.rotate(across - EmberStrip.along(here.angle) * step)
                }
            }
        }
        let right = cross(ahead, n)
        let x = dot(goal, right), y = dot(goal, ahead)
        let length = (x * x + y * y).squareRoot()
        return length > 0.001 ? SIMD2(x, y) / length : SIMD2(0, 1)
    }

    init?(_ f: Flight, camera: Camera, aspect: Float) {
        let detour = Self.emberDetour(f)
        guard let stick = Self.bearing(f, detour: detour) else { return nil }
        // The small sparks need a finer turn than the broad landing pad.
        let turn = f.trail == nil ? Flight.smooth((0.975 - stick.y) / 0.13)
            : Flight.smooth((0.996 - stick.y) / 0.035)
        // Let the higher home star take over as it clears the trees.
        let distanceToGoal = (f.objectiveTarget - f.position).length
        let far = f.objective == .home ? Flight.smooth((distanceToGoal - 9.1) / 1.5)
            : Flight.smooth((distanceToGoal - 4.5) / 2.1)
        let strength = detour == nil ? max(turn, far * 0.87) : 1
        guard strength > 0.15 else { return nil }
        self.stick = stick
        if let trail = f.trail {
            paper = trail.returning ? tint(0xffe997) : tint(0xffd9ed)
            shadow = trail.returning ? tint(0x32c6bd) : tint(0xe34891)
            edge = trail.returning ? tint(0x83ffeb) : tint(0xff78b5)
        } else {
            paper = tint(0xfff5a7)
            shadow = tint(0xffb22a)
            edge = tint(0xffdb5f)
        }

        // Face the folded paper toward the eye. On a close dolly there
        // is little room above the visor, so sweep out over one shoulder.
        let head = f.position + f.up * 1.06 - camera.eye
        let distance = dot(head, camera.forward)
        guard distance > 0.3 else { return nil }
        let span = 2 * distance * tan(camera.verticalFOV * 0.5)
        let x = dot(head, camera.right) / span
        let y = dot(head, camera.vertical) / span
        let gap = 0.40 / span + 0.075
        let top: Float = aspect > 1.12 ? 0.26 : 0.191 + 0.029 * Flight.smooth((aspect - 0.62) / 0.20)
        let above = Flight.smooth((y - top) / gap)
        let room = Flight.smooth((y + gap - top - 0.022) / 0.105)
            * (1 - above)
        let angle = 1.20 * stick.x * (1 - room) + (stick.x < 0 ? -1.48 : 1.48) * room
        let side = 0.44 * aspect - 0.036
        let u = max(-side, min(side, x + gap * sin(angle)))
        let v = min(top - 0.04 * above, max(-0.14, y + gap * cos(angle)))
        let ray = camera.forward * distance + (camera.right * u + camera.vertical * v) * span
        center = camera.eye + ray * 0.79
        let radius = span * 0.79 * (aspect > 1.12 ? 0.043 : 0.036) * strength
        nose = (camera.right * stick.x + camera.vertical * stick.y) * radius
        wing = (camera.right * stick.y - camera.vertical * stick.x) * radius
        lift = -camera.forward * radius
    }
}

extension OrbitMesh {
    mutating func paperArrow(_ g: WalkingGuide, time: Float) {
        let ink = tint(0x16182c)
        let nose = g.nose, wing = g.wing
        let center = g.center + nose * (0.074 * sin(time * 5))
        let tip = center + nose
        let notch = center - nose * 0.22
        for sign: Float in [-1, 1] {
            let side = wing * sign
            let end = center - nose * 0.64 + side * 0.68
            tri(tip + nose * 0.23, notch - nose * 0.13, end + side * 0.23 - nose * 0.25, ink, glow: 1)
            let front = g.lift * 0.05
            let fold = notch + g.lift * 0.16
            let edge = center + side * 0.34 + front
            let paper = sign < 0 ? g.paper : g.shadow
            tri(tip + front, fold, end + front, paper, glow: 1)
            tri(tip + front, edge, end + front, g.edge, glow: 1)
        }
        let jewel = center - 0.69 * nose
        quad(jewel + wing * 0.16, jewel + nose * 0.24, jewel - wing * 0.16, jewel - nose * 0.24,
             tint(0x81fff0), glow: 1)
    }

    /// Meadow is already lit. Gather the six colors above the pad so that
    /// it reads as a destination again on the last walk to the observatory.
    mutating func homeStar(_ f: Flight, time: Float) {
        let up = Vector3(0, 1, 0)
        let foot = f.planet(.meadow).beacon
        let toward = f.position - foot
        let far = Flight.smooth((toward.length - 2.5) / 4.0)
        let center = foot + up * (2.4 + far * 2.75 + 0.075 * sin(time * 2))
        let right = cross(up, toward).normalized(or: f.right)
        let radius = 0.57 + far * 0.34
        let gold = tint(0xffdf70)
        for world in PlanetID.allCases {
            let turn = Float(world.rawValue) * .pi / 3 + time * 0.76
            let ray = (right * cos(turn) + up * sin(turn)) * radius
            let side = (right * sin(turn) - up * cos(turn)) * radius
            let tip = center + ray
            let left = center + ray * 0.59 + side * 0.17
            let back = center + ray * 0.33
            let edge = center + ray * 0.59 - side * 0.17
            tri(tip, left, back, world.voiceColor, glow: 1)
            tri(tip, back, edge, world.voiceColor * 0.69, glow: 1)
        }
        sphere(center, .init(repeating: 0.26 * radius), gold, sides: 8, rings: 5, glow: 1)
        for i in 0..<8 {
            let step = (Float(i) + time * 2).truncatingRemainder(dividingBy: 8) / 8
            let p = foot + (center - foot - up * radius) * step
            let x = right * 0.058, y = up * 0.11
            quad(p + x, p + y, p - x, p - y, gold, glow: 1)
        }
    }
}
