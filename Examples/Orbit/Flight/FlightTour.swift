import ShakerGeometry

/// A recorded controller run for captures, plus a route follower for
/// exercising a new orbit phase. Both use the same controls as the player.
struct FlightTour: Sendable {
    private var last: FlightObjective?
    private var age = 0

    /// Start a fresh Flight and feed one sample per tick. The recording
    /// contains no poses, camera overrides, checkpoints or world edits.
    static let inputs: [FlightInput] = {
        let runs: [(Int, FlightInput)] = [
            // First leap, then walk to Frost's beacon.
            (216, .init()), (1, .init(jump: true)), (361, .init()),
            (76, .init(move: [0.03, 1])),
            // Tide. Hold the field long enough to catch the pearl.
            (216, .init()), (1, .init(jump: true)), (295, .init()),
            (105, .init(move: [-0.02, 1])), (13, .init()),
            (110, .init(action: true)),
            // Cross to Ember and latch its arch.
            (199, .init()), (1, .init(jump: true)), (440, .init()),
            (83, .init(move: [0.04, 1])), (24, .init()),
            (1, .init(action: true)), (173, .init()),
            // Follow the ceiling to the bell, drop and walk uphill.
            (120, .init(move: [-0.12, 0.99])), (44, .init(move: [-0.23, 0.97])),
            (76, .init()), (1, .init(jump: true)), (240, .init()),
            (120, .init(move: [-0.99, 0.15])), (60, .init(move: [-0.98, 0.18])),
            // Catch Chime's pulse.
            (216, .init()), (1, .init(jump: true)), (350, .init()),
            (88, .init(move: [-0.22, 0.98])), (49, .init()),
            (1, .init(action: true)),
            // Swing around Eclipse. Carry the chord home and watch dawn.
            (216, .init()), (1, .init(jump: true)), (568, .init()),
            (120, .init(move: [-0.02, 1])), (99, .init(move: [-0.06, 1])),
            (620, .init()),
        ]
        return runs.flatMap { Array(repeating: $0.1, count: $0.0) }
    }()

    mutating func input(for flight: Flight) -> FlightInput {
        let objective = flight.objective
        if objective != last {
            age = 0
            last = objective
        }
        defer { age += 1 }
        switch objective {
        case .launch, .sling: return FlightInput(jump: age == 216)
        case .cave, .beacon, .home, .ceiling, .returnToPad, .overtone:
            if age < (objective == .cave ? 192 : 98) { return .init() }
            let delta = flight.objectiveTarget - flight.position
            let x = dot(delta, flight.right), y = dot(delta, flight.forward)
            let magnitude = max(0.01, (x * x + y * y).squareRoot())
            return FlightInput(move: [x / magnitude, y / magnitude])
        case .pearl: return FlightInput(action: age > 12)
        case .latch: return FlightInput(action: age == 24)
        case .resonance: return FlightInput(action: age > 48 && flight.chimeReady)
        case .drop: return FlightInput(jump: age == 76)
        case .crossing, .rise, .flyby, .recover, .dawn, .trial: return .init()
        }
    }
}
