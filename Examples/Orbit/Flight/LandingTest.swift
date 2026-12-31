import Foundation
import ShakerWorld

/// A playable input prefix and the expectation to keep beside it. The
/// snapshot is always made locally, never loaded from a shared take.
struct LandingTest {
    struct Expectation: Codable {
        let launch: Int
        let branch: String
        let outcome: String
    }

    let fixture: Data
    let launch: Int
    let approach: Int
    let branch: String
    let outcome: String
    let arrived: Bool

    enum Failure: Error, Equatable, CustomStringConvertible {
        case noMiss
        case noExpectation
        case wrongAttempt(Int)
        case differentBranch
        case outcome(expected: String, actual: String)
        case snapshot(Int)

        var description: String {
            switch self {
            case .noMiss: "No failed landing in this take."
            case .noExpectation: "Choose a landing test, or use --capture-landing with a replay."
            case .wrongAttempt(let launch): "Could not replay the same flight from tick \(launch)."
            case .differentBranch: "The input history or route differs from the captured flight."
            case .outcome(let expected, let actual): "Expected \(expected), got \(actual)."
            case .snapshot(let tick): "The restored approach diverged from the original at tick \(tick)."
            }
        }
    }

    static func check(_ file: FlightArchive, requireArrival: Bool = false) throws -> Self {
        let take = try file.recording()
        guard let goal = file.landing else { throw Failure.noExpectation }
        let suffix = "@\(take.duration)"
        guard (0..<take.duration).contains(goal.launch), goal.branch.utf8.count <= 80,
              goal.outcome.utf8.count <= 64, goal.outcome.hasSuffix(suffix),
              goal.outcome.count > suffix.count,
              goal.outcome.dropLast(suffix.count).allSatisfy({ $0.isASCII && $0.isLetter })
        else { throw RecordingError.incompatible }
        return try check(take, launch: goal.launch, branch: goal.branch,
                         expected: requireArrival ? "arrival" : goal.outcome)
    }

    static func check(_ take: Recording<Flight>, launch: Int, branch: String, expected: String) throws -> Self {
        let result = try replay(take, at: launch, verifyEarlierLandings: true)
        guard result.branch == branch else { throw Failure.differentBranch }
        guard expected == "arrival" ? result.arrived : result.outcome == expected else {
            throw Failure.outcome(expected: expected, actual: result.outcome)
        }
        return result
    }

    private enum Miss {
        case recovery(FlightLoss), missedRing, missedSwing

        var rawValue: String {
            switch self {
            case .recovery(let reason): reason.rawValue
            case .missedRing: "missedRing"
            case .missedSwing: "missedSwing"
            }
        }
    }

    private struct Departure {
        enum Kind { case transfer, hop, spring, swing }
        let tick: Int
        let from: PlanetID
        let target: PlanetID
        let kind: Kind
        let retries: Int?

        init(tick: Int, from: PlanetID, state: Flight) {
            self.tick = tick
            self.from = from
            retries = state.countermelody?.retries
            if state.guided {
                kind = .transfer
                target = state.goal == .eclipse ? .meadow : state.goal
            } else {
                // The campaign goal names the next beacon even during a
                // local jump or a trial on the current planet.
                target = from
                if state.trialWorld == .meadow && state.countermelody?.burst.fired == true { kind = .spring }
                else if state.countermelody?.swing.swinging == true { kind = .swing }
                else { kind = .hop }
            }
        }

        func trialMiss(at state: Flight) -> Miss? {
            // A failed swing charges a retry in midair, before touchdown.
            let track = state.countermelody
            switch kind {
            case .spring:
                let passed = track?.cleared.contains(.meadow) == true && track?.retries == retries
                return passed ? nil : .missedRing
            case .swing:
                let passed = state.onStrip && track?.swing.crossed == true && track?.retries == retries
                return passed ? nil : .missedSwing
            default: return nil
            }
        }
    }

    /// Capture the first miss, or inspect a specific launch including a retry.
    /// A saved test must also fail if an earlier landing starts going wrong.
    static func replay(_ recording: Recording<Flight>, at requested: Int? = nil,
                       verifyEarlierLandings: Bool = false) throws -> Self {
        let search = try Search(recording, at: requested, verifyEarlierLandings: verifyEarlierLandings)
        while true {
            if let result = try search.advance() { return result }
        }
    }

    /// Theater inspects a private world in short batches so a long search
    /// can be cancelled without moving the camera or changing the take.
    final class Search {
        private let take: Recording<Flight>
        private let requested: Int?
        private let verifyEarlierLandings: Bool
        private let world = Expedition(clock: .init(.manual)) { SolarSystem() }
        private var departure: Departure?

        init(_ recording: Recording<Flight>, at requested: Int? = nil, verifyEarlierLandings: Bool = false) throws {
            take = try FlightArchive(recording).recording()
            self.requested = requested
            self.verifyEarlierLandings = verifyEarlierLandings
        }

        func advance() throws -> LandingTest? {
            let end = min(take.duration, world.tick + 2 * Flight.tickRate)
            for tick in world.tick..<end {
                guard let input = take.input(at: tick) else { throw RecordingError.incompatible }
                let ground = world.state.ground
                let before = ground == nil ? world.state : nil
                world.advance(input)
                let state = world.state
                // A second jump press in midair can apply an impulse. The real
                // departure is the step off the surface, not the last button edge.
                if let ground, state.ground == nil {
                    departure = Departure(tick: tick, from: ground, state: state)
                }
                guard let flight = departure, let before, let landed = state.ground else { continue }
                departure = nil
                if state.encores != before.encores || input.reset && take.input(at: tick - 1)?.reset != true { continue }

                // Wrong-planet landings need a manual retry and count zero falls.
                // Automatic recovery instead reports the checkpoint as ground.
                let loss = state.failures > before.failures ? state.lastLoss.map(Miss.recovery) : flight.trialMiss(at: state)
                let failed = loss != nil || state.objective == .recover || flight.kind == .transfer && landed != flight.target
                if let requested, requested != flight.tick {
                    if requested < flight.tick || failed && verifyEarlierLandings { throw Failure.wrongAttempt(requested) }
                    continue
                }
                if requested == nil && !failed { continue }

                let approach = max(flight.tick + 1, world.tick - Flight.tickRate)
                let recorded = requested == nil ? world.recording : take
                let fixture = try FlightArchive(recorded).data()
                try LandingTest.verifyApproach(world, from: approach, beforeImpact: before)
                // Include the departure in the FNV-1a fingerprint. An earlier
                // crossing on the same route must not satisfy an arrival check.
                let seed = UInt64(14_695_981_039_346_656_037) ^ UInt64(flight.tick)
                let id = fixture.reduce(seed) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
                let route = "\(flight.from)-\(flight.target)-\(String(id, radix: 16))"
                let result = loss?.rawValue ?? String(describing: landed)
                let outcome = "\(result)@\(state.tick)"
                let goal = Expectation(launch: flight.tick, branch: route, outcome: outcome)
                let file = try FlightArchive(recorded, landing: goal).data()
                return LandingTest(fixture: file, launch: flight.tick, approach: approach, branch: route,
                                   outcome: outcome, arrived: !failed && landed == flight.target)
            }
            if end < take.duration { return nil }
            if let requested { throw Failure.wrongAttempt(requested) }
            throw Failure.noMiss
        }
    }

    private static func verifyApproach(_ world: Expedition, from approach: Int, beforeImpact: Flight) throws {
        let end = world.state
        world.seek(to: approach)
        let snapshot = try JSONEncoder().encode(world.state)
        let restored = Expedition(clock: .init(.manual)) { SolarSystem() }
        restored.restore(try JSONDecoder().decode(Flight.self, from: snapshot))
        guard restored.state == world.state else { throw Failure.snapshot(approach) }
        // World.restore starts a new timeline at zero. The flight and its
        // inputs retain their absolute ticks from the beginning of the take.
        for tick in approach..<end.tick {
            // Recovery replaces position and velocity in the impact step.
            // Compare the last airborne state before those values disappear.
            if tick == beforeImpact.tick && restored.state != beforeImpact { throw Failure.snapshot(tick) }
            guard let input = world.recording.input(at: tick) else { throw RecordingError.incompatible }
            restored.advance(input)
        }
        guard restored.tick == end.tick - approach, restored.state == end else {
            throw Failure.snapshot(end.tick)
        }
    }
}
