import ShakerGeometry

/// The linked Swift function and live replacements share this call site.
/// Record the decision with the controls, so a take needs no compiler.
extension Flight {
    @MainActor
    func activating(_ command: FlightInput,
                    using evaluate: @MainActor (Float, Float, Float, Float) -> Float) -> FlightInput {
        guard command.jump, !jumpHeld, !inverted, !command.reset else { return command }
        let acceleration = gravity(at: position).length
        let impulse = evaluate(speed, acceleration, energy, ground == nil ? 1 : 0)
        guard impulse.isFinite, (-12...12).contains(impulse), impulse != 0 else { return command }
        var result = command
        if ground == nil { result.airImpulse = impulse }
        else { result.boost = impulse }
        return result
    }
}
