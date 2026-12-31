import Foundation
import ShakerGeometry

enum FlightObjective: String, Codable, Sendable {
    case launch, crossing, beacon, returnToPad, recover, trial, overtone
    case pearl, cave, latch, rise, ceiling, drop, resonance, sling, flyby, home, dawn
}

extension Flight {
    var objective: FlightObjective {
        if let trail, ground == trail.planet { return .overtone }
        if won { return .dawn }
        if let id = trialWorld {
            return ground == nil || ground == id ? .trial : .recover
        }
        if inverted {
            if !onStrip { return .rise }
            return emberBell ? .drop : .ceiling
        }
        if ground == nil { return guided && checkpoint == .chime ? .flyby : .crossing }
        if ground == checkpoint {
            if !canLaunch { return .returnToPad }
            return goal == .eclipse ? .sling : .launch
        }
        if ground != goal { return .recover }
        if goal == .meadow { return .home }
        if goal == .ember && !emberBell && countermelody == nil { return latchPoint == nil ? .cave : .latch }
        if nearBeacon {
            if goal == .tide && pearlCharge < 1 { return .pearl }
            if goal == .chime && !chimeSynced { return .resonance }
        }
        return .beacon
    }

    var objectiveTarget: Vector3 {
        switch objective {
        case .trial: return trialTarget
        case .overtone:
            guard let trail else { return destination }
            return trail.target(on: planet(trail.planet))
        case .recover, .returnToPad: return planet(checkpoint).beacon
        case .pearl: return tidePearl ?? destination
        case .cave: return caveApproach
        case .latch: return caveEntrance
        case .rise, .ceiling: return ceilingBell ?? destination
        case .drop: return planet(.ember).center
        case .resonance: return chimeBubble.center
        case .sling, .flyby:
            return goal == .eclipse ? planet(.eclipse).center + [0, 1, 6] : destination
        default: return destination
        }
    }

    var hint: String {
        if discoveryAge < 2 { return allSecrets ? "All five overtones found" : "A hidden overtone!" }
        if canLaunch && jumpHeld { return "Release Jump, then jump again" }
        if let recoveryHint { return recoveryHint }
        if orbiting != nil { return "In orbit. Hold back to land" }
        if drifting { return "Drifting away. Retry at the beacon" }
        switch objective {
        case .trial: return trialHint ?? "Follow the ring"
        case .overtone:
            if trail?.returning == true { return "Follow the trail back to the beacon" }
            if trail?.index == 0 { return "Listen at the beacon" }
            return ground == .meadow ? "Follow the echo beyond the meadow" : "Follow the pink sparks"
        case .launch:
            switch goal {
            case .frost: return "Jump to Frost"
            case .tide: return "Jump to Tide"
            case .ember: return "Jump to Ember"
            default: return "Jump to Chime"
            }
        case .crossing:
            if firstTransfer { return "Coast through the time bubble" }
            return guided ? "Steer gently to land" : "Steer in the air"
        case .beacon: return "Walk to the beacon"
        case .returnToPad: return secretProximity > 0.45 ? "Follow the hidden tone" : "Return to the lit beacon"
        case .recover: return "Retry from your last beacon"
        case .pearl: return "Hold the device to pull the pearl"
        case .cave: return "Walk into the glowing arch"
        case .latch: return "Tap the device to flip gravity"
        case .rise: return "Follow the pull"
        case .ceiling: return "Walk the ceiling to the bell"
        case .drop: return "Jump to drop back down"
        case .resonance:
            if actionLock { return "Release for the next pulse" }
            return chimeReady ? "Tap the device now" : "Wait for the bubble"
        case .sling: return "Jump to swing around Eclipse"
        case .flyby: return goal == .eclipse ? "Ride the curve" : "Glide home"
        case .home:
            return clueWorld == .meadow ? "One echo remains. Pause to listen" : "Carry the chord to the beacon"
        case .dawn: return allSecrets ? "The whole sky sings" : "The lost chord rings again"
        }
    }

    /// The unsteered first leap already lands by the bell. Let the pilot
    /// feel the local clock before asking for a midair correction.
    var firstTransfer: Bool {
        guided && checkpoint == .meadow && goal == .frost && countermelody == nil
    }

    /// Six shades keep the overlay still between the two edges of the
    /// bubble. The underlying simulation and music use the continuous rate.
    var bubbleTint: Int {
        guard firstTransfer else { return 0 }
        return Int((Self.smooth((1 - timeScale) / 0.44) * 5).rounded())
    }

    var nearBeacon: Bool { ground == goal && (position - destination).length <= 1.55 }

    var tidePearl: Vector3? {
        guard pearlCharge < 1 else { return nil }
        if trialWorld == .tide { return countermelody?.current.pearl(in: planet(.tide)) }
        let angle = time * 0.83
        let wave = Vector3(2.7 * cos(angle), 1.35 + 0.42 * sin(3 * angle), 2.7 * sin(angle))
        let loose = planet(.tide).beacon + wave
        let held = position + up * 0.92 + forward * 0.55
        return loose + (held - loose) * Self.smooth(pearlCharge)
    }

    var chimeBubble: FlightBubble {
        let sweep = Vector3(4.5 * sin(time * 1.32), 0.35, 0)
        return FlightBubble(center: planet(.chime).beacon + sweep, radius: 2.55, scale: 0.32)
    }

    /// The wave strikes the bell. Its note can still be caught as the
    /// bubble moves on, while the pilot stays at the beacon.
    var chimeReady: Bool {
        guard goal == .chime, nearBeacon, !chimeSynced, !actionLock, countermelody == nil else { return false }
        return tick < (chimeSustainUntil ?? 0) || chimeBubble.rate(at: position) < 0.75
    }

    /// The same device can grab local objects. Consume each press through
    /// release so collecting a voice can't also launch a field on the player.
    mutating func interact(_ input: FlightInput, pulse: Bool, dt: Float) -> Bool {
        if !input.action { actionLock = false }
        if pearlCharge < 1 && !(objective == .pearl && input.action) {
            pearlCharge = max(0, pearlCharge - 2 * dt)
        }
        if actionLock { release(); return true }
        if trialWorld != nil { return playTrial(input, dt: dt) }
        switch objective {
        case .pearl where input.action:
            release()
            tool = .attract
            toolTarget = tidePearl
            pearlCharge = min(1, pearlCharge + dt * 1.3)
            if pearlCharge == 1 { actionLock = true }
            return true
        case .resonance where input.action:
            release()
            actionLock = true
            if pulse {
                tool = .tether
                toolTarget = chimeBubble.center
                chimeSynced = true
            }
            return true
        default: return false
        }
    }

    var canLightBeacon: Bool {
        guard nearBeacon && !won && trialWorld == nil && trail == nil else { return false }
        switch goal {
        case .tide: return countermelody != nil || pearlCharge == 1
        case .ember: return countermelody != nil || (emberBell && !inverted)
        case .chime: return countermelody != nil || chimeSynced
        default: return true
        }
    }
}
