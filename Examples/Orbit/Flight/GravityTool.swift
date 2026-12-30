import Foundation
import ShakerGeometry

enum GravityTool: String, CaseIterable, Codable, Sendable {
    case attract, repel, anchor, tether
}

extension Flight {
    /// Each mode applies an acceleration in metres per second squared.
    /// Releasing a field keeps the velocity it imparted.
    mutating func operate(_ input: FlightInput, dt: Float) {
        if let mode = input.tool, mode != tool {
            release()
            tool = mode
        }
        guard input.action && energy > 0 else {
            release()
            if !input.action && ground != nil { energy = min(1, energy + dt * 1.25) }
            return
        }

        if toolTarget == nil {
            switch tool {
            case .attract: toolTarget = position + up * 5 + forward * 1.4
            case .repel: toolTarget = position - up * 1.9 - forward * 0.45
            case .anchor: toolTarget = position
            case .tether:
                let reach = destination - position
                let pull = reach.length < 11 && reach.length > 3 ? reach : up * 6 + forward * 4
                toolTarget = position + pull
                tetherLength = pull.length * 0.66
            }
        }
        guard let target = toolTarget else { return }
        let delta = target - position
        let axis = delta.normalized()
        let acceleration: Vector3
        switch tool {
        case .attract:
            acceleration = axis * (toolPower * min(1, 36 / max(1, delta.lengthSquared)))
        case .repel:
            acceleration = -axis * (toolPower * 1.75 * min(1, 5 / max(1, delta.lengthSquared)))
        case .anchor:
            if ground != nil { toolTarget = position; toolAcceleration = .zero; return }
            acceleration = delta * 24 - velocity * 8 - gravity(at: position)
        case .tether:
            let stretch = delta.length - (tetherLength ?? delta.length)
            let tension = stretch > 0 ? max(0, stretch * 20 - dot(axis, velocity) * 4) : 0
            acceleration = axis * tension
        }
        let limit = max(0, toolPower * 2)
        toolAcceleration = acceleration.normalized() * min(limit, acceleration.length)
        energy = max(0, energy - dt * (tool == .repel ? 2.5 : 0.68))
    }

    mutating func release() {
        toolTarget = nil
        toolAcceleration = .zero
        tetherLength = nil
    }
}
