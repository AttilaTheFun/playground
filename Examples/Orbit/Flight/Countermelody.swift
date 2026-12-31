import Foundation
import ShakerGeometry

/// Optional second journey. The normal flight never creates this state.
/// Each trial has its own interaction rules and uses the ordinary integrator.
struct Countermelody: Codable, Equatable, Sendable {
    var cleared: Set<PlanetID> = []
    var retries = 0
    var elapsed: Float = 0
    var burst = RepelTrial()
    var ice = AnchorTrial()
    var current = AttractTrial()
    var swing = TetherTrial()
    var pulse = PulseTrial()
    var bend: EclipseTrial?
}

/// Keep the timing decision in the trial. The pilot can then name the
/// actual button without interpreting a sentence or reevaluating the trial.
enum TrialCue: Sendable {
    case guide(String), hold(String), release(String), press(String)
    case jump(String), releaseJump, retry, steer(String)

    func text(tool: String, jump: String? = nil, retry: String? = nil, press: String = "Tap") -> String {
        switch self {
        case .guide(let text): return text
        case .hold(let goal): return "Hold \(tool) \(goal)"
        case .release(let goal): return "Release \(tool) \(goal)"
        case .press(let goal): return "\(press) \(tool) \(goal)"
        case .jump(let goal): return (jump.map { "Press \($0)" } ?? "Jump") + " " + goal
        case .releaseJump: return "Release \(jump ?? "Jump") for the next wave"
        case .retry: return retry.map { "Press \($0) to retry" } ?? "Retry from the edge of the strip"
        case .steer(let direction): return "Steer \(direction) or hold \(tool)"
        }
    }
}

struct TrialPresentation: Sendable {
    var name: String
    var cue: TrialCue
    var hint: String { cue.text(tool: tool.rawValue.capitalized) }
    var tool: GravityTool
    var rings: [TrialRing]
    var progress: Float
    var ready: Bool
}

/// The same markers feed guidance, rendering and collision tests.
struct TrialRing: Codable, Equatable, Sendable {
    var center: Vector3
    var normal: Vector3
    var radius: Float
    var active: Bool
    var complete: Bool
    var tool: GravityTool

    /// Sweep a segment through the plane. A circle cannot be collected by
    /// standing near it, brushing the outside, or flying through backwards.
    func crossed(from a: Vector3, to b: Vector3) -> Bool {
        let start = dot(a - center, normal)
        let end = dot(b - center, normal)
        guard start <= 0 && end > 0 else { return false }
        let hit = a + (b - a) * (-start / (end - start))
        return (hit - center).length <= radius
    }
}

extension Flight {
    var trialWorld: PlanetID? {
        guard let track = countermelody, !won else { return nil }
        if track.bend != nil && !track.cleared.contains(.eclipse) { return .eclipse }
        guard !track.cleared.contains(checkpoint) else { return nil }
        switch checkpoint {
        case .meadow, .frost, .tide, .ember, .chime: return checkpoint
        default: return nil
        }
    }

    var trialPresentation: TrialPresentation? {
        guard let track = countermelody else { return nil }
        switch trialWorld {
        case .meadow:
            return TrialPresentation(name: "Meadow spring", cue: track.burst.cue(in: self),
                                     tool: .repel, rings: track.burst.rings(in: self),
                                     progress: track.burst.progress, ready: track.burst.ready)
        case .frost:
            return TrialPresentation(name: "Frost relay", cue: track.ice.cue(in: self),
                                     tool: .anchor, rings: track.ice.rings(in: self),
                                     progress: track.ice.progress, ready: track.ice.ready)
        case .tide: return track.current.presentation(in: self)
        case .ember: return track.swing.presentation(in: self)
        case .chime: return track.pulse.presentation(in: self)
        case .eclipse: return track.bend?.presentation(in: self)
        default: return nil
        }
    }
    var trialTool: GravityTool? { trialPresentation?.tool }
    var trialName: String? { trialPresentation?.name }
    var trialRings: [TrialRing] { trialPresentation?.rings ?? [] }
    var trialProgress: Float { trialPresentation?.progress ?? 0 }
    var trialReady: Bool { trialPresentation?.ready ?? false }
    var trialHint: String? { trialPresentation?.hint }

    var trialTarget: Vector3 {
        if trialWorld == .meadow && !atSpring && ground != nil { return planet(.meadow).beacon }
        if trialWorld == .ember { return emberTarget }
        if trialWorld == .eclipse && countermelody?.bend?.far.complete == true { return planet(.meadow).beacon }
        return trialRings.first(where: \.active)?.center ?? planet(checkpoint).beacon
    }

    mutating func resetTrial(retrying: Bool) {
        guard let id = trialWorld else { return }
        let counted = id == .meadow && countermelody?.burst.missed == true ||
            id == .ember && countermelody?.swing.missed == true
        if retrying && !counted { countermelody?.retries += 1 }
        countermelody?.elapsed = 0
        switch id {
        case .meadow:
            countermelody?.burst = RepelTrial()
            forward = planet(id).rotation.rotate([0, 0, -1])
            tool = .repel
        case .frost:
            countermelody?.ice.held = 0
            tool = .anchor
        case .tide:
            countermelody?.current.returnPearl()
            tool = .attract
        case .ember: resetSwing()
        case .chime:
            countermelody?.pulse.sustainUntil = nil
            tool = .tether
        default: break
        }
        if retrying && id != .meadow && !inverted {
            let target = trialTarget - position
            forward = (target - normal * dot(target, normal)).normalized(or: forward)
        }
    }

    mutating func playTrial(_ input: FlightInput, dt: Float) -> Bool {
        switch trialWorld {
        case .meadow: return playSpring(input, dt: dt)
        case .frost: return playIce(input, dt: dt)
        case .tide: return playCurrent(input, dt: dt)
        case .ember:
            release()
            tool = .anchor
            return true
        case .chime: return playPulse(input)
        case .eclipse: return playBend(input, dt: dt)
        default: return false
        }
    }

    mutating func checkTrial(from previous: Vector3) {
        guard trialWorld != nil else { return }
        countermelody?.elapsed += Flight.dt
        switch trialWorld {
        case .meadow: checkSpring(from: previous)
        case .frost:
            if countermelody?.ice.finished == true { finishTrial(.frost) }
        case .tide:
            if countermelody?.current.finished == true {
                pearlCharge = 1
                finishTrial(.tide)
            }
        case .ember:
            if emberBell && !inverted && ground == .ember && (position - planet(.ember).beacon).length <= 1.55 {
                finishTrial(.ember)
            }
        case .chime:
            if var pulse = countermelody?.pulse {
                pulse.listen(in: self)
                countermelody?.pulse = pulse
            }
        case .eclipse: checkBend(from: previous)
        default: break
        }
    }

    mutating func finishTrial(_ id: PlanetID) {
        countermelody?.cleared.insert(id)
        lit.insert(id)
        release()
        energy = 1
        actionLock = true
    }
}
