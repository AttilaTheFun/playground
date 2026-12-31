import ShakerGeometry

struct TrialEcho: Equatable, Sendable {
    let position: Vector3
    let up: Vector3
    let right: Vector3
    let forward: Vector3
}

extension Flight {
    /// A collected overtone remembers where to stand and aim the device.
    /// It previews the right glove on the next beat without applying input.
    /// The complete set also reveals the outer line around Eclipse.
    var trialEcho: TrialEcho? {
        guard let id = trialWorld, id == .eclipse ? allSecrets : secrets.contains(id),
              let track = countermelody, let cue = trialPresentation else { return nil }
        let body = planet(id)
        let rings = cue.rings
        let active = rings.first(where: \.active)
        let spot: Vector3
        let axis: Vector3
        let aim: Vector3
        switch id {
        case .meadow:
            guard let active else { return nil }
            axis = active.normal
            if !track.burst.fired { spot = body.beacon }
            else { spot = active.center - axis * (track.burst.passed ? 0.08 : 0.72) }
            aim = body.rotation.rotate([0, 0, -1])
        case .frost:
            guard let active else { return nil }
            axis = active.normal
            spot = active.center - axis * 0.08
            let next = rings.dropFirst(track.ice.completed + 1).first?.center ?? body.beacon
            aim = next - spot
        case .tide:
            guard let shore = rings.first else { return nil }
            axis = shore.normal
            spot = shore.center - axis * 0.07
            aim = track.current.pearl(in: body) - spot
        case .ember:
            if emberBell && !inverted {
                axis = [0, 1, 0]
                spot = body.beacon
                aim = planet(.chime).beacon - spot
            } else {
                let angle: Float
                if !inverted { angle = EmberStrip.entrance }
                else if track.swing.crossed { angle = TetherTrial.bell }
                else { angle = track.swing.swinging ? 1.55 : TetherTrial.edge }
                let radial = body.rotation.rotate(EmberStrip.outward(angle))
                axis = inverted ? -radial : radial
                spot = body.center + radial * (body.radius + (inverted ? EmberStrip.height : 0))
                aim = body.rotation.rotate(EmberStrip.along(angle))
            }
        case .chime:
            guard let active else { return nil }
            axis = active.normal
            spot = active.center - axis * 0.08
            aim = track.pulse.atPole ? planet(.eclipse).center - spot : body.beacon - spot
        case .eclipse:
            guard let active else { return nil }
            axis = up
            spot = active.center - axis * 0.72
            aim = active.normal
        }

        // A target straight above the glove has no bearing. Even there,
        // choose a tangent independent of which way the pilot is looking.
        let reference = abs(axis.y) < 0.9 ? Vector3(0, 1, 0) : Vector3(0, 0, -1)
        let hand = cross(aim, axis).normalized(or: cross(reference, axis).normalized())
        let tangent = cross(axis, hand).normalized()
        let lift: Float = cue.ready ? 0.92 : 0.68 + 0.12 * cue.progress
        let position = spot + axis * lift + hand * 0.21 + tangent * 0.36
        return TrialEcho(position: position, up: axis, right: hand, forward: tangent)
    }
}
