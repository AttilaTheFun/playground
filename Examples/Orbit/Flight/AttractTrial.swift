import Foundation
import ShakerGeometry

/// Two pearls drift on a horizontal current above Tide. Their velocity
/// belongs to the pearls. The pilot can walk while steering their pull.
struct AttractTrial: Codable, Equatable, Sendable {
    var completed = 0
    var point = SIMD2<Float>(-2.85, 0.18)
    var velocity = SIMD2<Float>.zero
    var pulling = false
    var missed = false

    private var side: Float { completed == 0 ? 1 : -1 }
    private var hoopZ: Float { -1.08 * side }
    var finished: Bool { completed == 2 }
    var progress: Float { min(1, max(0, (2.85 + side * point.x) / 2.85)) }

    private func worldPoint(_ point: SIMD2<Float>, in tide: FlightPlanet) -> Vector3 {
        tide.center + tide.rotation.rotate([point.x, tide.radius + 1.16, point.y])
    }

    func pearl(in tide: FlightPlanet) -> Vector3 { worldPoint(point, in: tide) }

    private func hoop(_ index: Int, in tide: FlightPlanet, active: Bool) -> TrialRing {
        let facing: Float = index == 0 ? 1 : -1
        return TrialRing(center: worldPoint([0, -1.08 * facing], in: tide),
                         normal: tide.rotation.rotate([facing, 0, 0]), radius: 0.9,
                         active: active && index == completed, complete: index < completed, tool: .attract)
    }

    private func aim(in flight: Flight) -> SIMD2<Float> {
        let world = flight.planet(.tide)
        let local = world.rotation.inverse.rotate(flight.position - world.center)
        return [local.x, local.z]
    }

    func aligned(in flight: Flight) -> Bool {
        guard flight.ground == .tide && !missed else { return false }
        let feet = aim(in: flight)
        guard feet.x * side > 1.1 && point.x * side < 0 else { return false }
        let fraction = -point.x / (feet.x - point.x)
        let along = point.y + (feet.y - point.y) * fraction
        return abs(along - hoopZ) < 0.82
    }

    func presentation(in flight: Flight) -> TrialPresentation {
        let world = flight.planet(.tide)
        let ready = aligned(in: flight) && (pulling || flight.energy >= 0.55)
        let x = 2.38 * side, z = -2.14 * side
        let y = (world.radius * world.radius - x * x - z * z).squareRoot()
        let up = world.rotation.rotate([x, y, z]).normalized()
        let spot = TrialRing(center: world.center + up * (world.radius + 0.07), normal: up,
                             radius: 0.94, active: !ready, complete: false, tool: .attract)
        let rings = [spot, hoop(0, in: world, active: ready), hoop(1, in: world, active: ready)]
        let cue: TrialCue
        if flight.actionLock { cue = .release("for the next pearl") }
        else if !pulling && flight.energy < 0.55 { cue = .release("to recharge") }
        else if missed { cue = pulling ? .release("to recall the pearl") : .guide("Let the pearl drift back") }
        else if pulling { cue = .guide("Steer the pearl through the hoop") }
        else if ready { cue = .hold("to pull the pearl") }
        else { cue = .guide("Stand in the shore ring") }
        return TrialPresentation(name: "Tide crossing", cue: cue, tool: .attract,
                                 rings: rings, progress: progress, ready: ready)
    }

    mutating func returnPearl() {
        point = SIMD2(-2.85, 0.18) * side
        velocity = .zero
        missed = false
        pulling = false
    }

    mutating func update(in flight: Flight, holding: Bool, dt: Float) -> Bool {
        let tide = flight.planet(.tide)
        let time = flight.countermelody?.elapsed ?? 0
        let start = point
        pulling = holding && flight.ground == .tide && flight.energy > 0
        if pulling {
            let target = aim(in: flight)
            let delta = target - point
            let distance = (delta.x * delta.x + delta.y * delta.y).squareRoot()
            let pull = flight.toolPower * 0.62 / max(0.6, distance)
            velocity += (delta * pull - velocity * 1.8) * dt
        } else {
            let home = SIMD2<Float>(-2.85 + 0.23 * sin(time), 0.18 + 0.35 * cos(time * 1.8)) * side
            velocity += ((home - point) * 18 - velocity * 7.5) * dt
            if point.x * side < -1.7 { missed = false }
        }
        point += velocity * dt
        if start.x * side <= 0 && point.x * side > 0 {
            let gate = hoop(completed, in: tide, active: true)
            if pulling && !missed && aim(in: flight).x * side > 1.1 &&
                gate.crossed(from: worldPoint(start, in: tide), to: pearl(in: tide)) {
                completed += 1
                returnPearl()
                return true
            }
            missed = true
        }
        return false
    }
}

extension Flight {
    mutating func playCurrent(_ input: FlightInput, dt: Float) -> Bool {
        guard var current = countermelody?.current else { return false }
        release()
        tool = .attract
        if current.update(in: self, holding: input.action, dt: dt) {
            actionLock = true
            energy = 1
        } else if current.pulling {
            toolTarget = current.pearl(in: planet(.tide))
            energy = max(0, energy - dt * 0.48)
        } else if !input.action && ground != nil {
            energy = min(1, energy + dt)
        }
        countermelody?.current = current
        return true
    }
}
