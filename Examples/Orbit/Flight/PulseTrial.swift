import ShakerGeometry

/// The wave travels through space while the planet rotates underneath.
/// Catch both crests on foot, then jump as the wave crosses the pole.
struct PulseTrial: Codable, Equatable, Sendable {
    var completed = 0
    var sustainUntil: Int?
    var atPole: Bool { completed == 2 }

    func ring(_ index: Int, on body: FlightPlanet) -> TrialRing {
        let x: Float = index == 0 ? 3 : index == 1 ? -3 : 0
        let y = (body.radius * body.radius - x * x).squareRoot()
        let axis = Vector3(x, y, 0).normalized()
        return TrialRing(center: body.center + axis * (body.radius + 0.08), normal: axis, radius: 1.1,
                         active: index == completed, complete: index < completed, tool: .tether)
    }

    func touching(_ flight: Flight) -> Bool {
        let next = ring(completed, on: flight.planet(.chime))
        return flight.ground == .chime && (flight.position - next.center).length <= next.radius
    }

    func progress(in flight: Flight) -> Float {
        let shift = flight.chimeBubble.center.x - flight.planet(.chime).beacon.x
        let level = atPole ? 1 - abs(shift) / 4.5 : (completed == 0 ? shift : -shift) / 4.5
        return min(1, max(0, level))
    }

    func ready(in flight: Flight) -> Bool {
        sustainUntil != nil && touching(flight)
    }

    /// A ring struck by the passing wave resonates for at least half a
    /// second. Stepping off it loses the beat. This also keeps the cue
    /// playable if the pilot enters on the trailing edge of the wave.
    mutating func listen(in flight: Flight) {
        guard touching(flight) else { sustainUntil = nil; return }
        let crest = progress(in: flight) >= (atPole ? 0.65 : 0.87) &&
            flight.chimeBubble.rate(at: flight.position + flight.up * 0.72) < 0.75
        if crest {
            if sustainUntil == nil { sustainUntil = flight.tick + 60 }
        } else if flight.tick >= (sustainUntil ?? 0) {
            sustainUntil = nil
        }
    }

    func presentation(in flight: Flight) -> TrialPresentation {
        let ready = ready(in: flight)
        let hint: String
        if !atPole && flight.actionLock { hint = "Release Tether for the next wave" }
        else if !touching(flight) { hint = atPole ? "Return to the middle ring" : "Stand on ring \(completed + 1) of 2" }
        else if atPole && flight.jumpHeld { hint = "Release Jump for the next wave" }
        else if atPole { hint = ready ? "Jump now to swing past Eclipse" : "Jump as the wave crosses the middle" }
        else { hint = ready ? "Tap Tether now" : "Tap Tether when the wave peaks" }
        let rings = (0...2).map { ring($0, on: flight.planet(.chime)) }
        return TrialPresentation(name: "Chime wave", hint: hint, tool: .tether,
                                 rings: rings, progress: ready ? 1 : progress(in: flight), ready: ready)
    }
}

extension Flight {
    /// Sample readiness before advancing the bubble, so the last frame
    /// of the prompt is a valid input even if the wave leaves this tick.
    mutating func catchPulse(tap: Bool, jump: Bool) -> Bool {
        guard let pulse = countermelody?.pulse, trialWorld == .chime else { return false }
        guard pulse.ready(in: self) else { return false }
        if pulse.atPole {
            guard jump else { return false }
            chimeSynced = true
            finishTrial(.chime)
        } else {
            guard tap else { return false }
            countermelody?.pulse.completed += 1
        }
        countermelody?.pulse.sustainUntil = nil
        return true
    }

    mutating func playPulse(_ input: FlightInput) -> Bool {
        release()
        tool = .tether
        if input.action {
            actionLock = true
            toolTarget = chimeBubble.center
        }
        return true
    }
}
