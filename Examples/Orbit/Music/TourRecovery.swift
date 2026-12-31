import ShakerWorld

/// Only a watched tour knows the next four controls in advance. Recover
/// at most one buffer of time that the live clock clipped on slow frames.
struct TourRecovery {
    static let ticks = AudioStartup.framesPerBuffer / OrbitScore.framesPerTick
    private var clipped = 0.0

    mutating func advance(_ world: Expedition, interval: Double, steps: Int,
                          inputs: [FlightInput], ready: Bool,
                          didAdvance: (FlightInput, Flight) -> Void) {
        guard ready, steps > 0, interval > 0, interval < 0.5,
              world.tick == world.recording.duration, world.tick + Self.ticks <= inputs.count else {
            clipped = 0
            return
        }
        // SimulationClock caps a live batch at 100 ms. A zero-step batch
        // after a seek or resynchronization cannot accrue time.
        let duration = Double(Self.ticks) / Double(Flight.tickRate)
        clipped = min(duration, clipped + max(0, interval - 0.100))
        guard clipped >= duration else { return }
        clipped = 0
        for tick in world.tick..<(world.tick + Self.ticks) {
            guard world.tick == tick, !world.state.won || world.state.dawn < 1 else { break }
            let input = inputs[tick]
            world.advance(input)
            didAdvance(input, world.state)
        }
    }
}
