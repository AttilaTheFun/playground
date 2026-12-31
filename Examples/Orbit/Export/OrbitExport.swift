#if os(macOS) || os(Linux)
/// Expose only the two built-in assets. Opening an Orbit checkout never
/// loads code from that folder into the editor.
public enum OrbitExport {
    public static let sampleRate = OrbitScore.sampleRate

    /// The same stereo mix as the guided flight, including the six bells.
    public static func soundtrack() throws -> [Int16] {
        var state = Flight()
        var score = OrbitScore()
        let controls = FlightTour.inputs
        var samples = [Int16]()
        samples.reserveCapacity(controls.count * OrbitScore.framesPerTick * 2)
        for input in controls {
            try Task.checkCancellation()
            state.step(input)
            score.follow(state)
            if controls.count - state.tick < 5 { score.fadeOut() }
            score.render(frames: OrbitScore.framesPerTick, into: &samples)
        }
        return samples
    }

    /// Triangle list with interleaved position, normal and sRGB tint.
    public static func courier() -> [SIMD4<Float>] { Pilot.mesh(PilotPose()).data }
}
#endif
