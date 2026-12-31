import Foundation
import ShakerWorld

/// Keep the same validated controller stream used by Theater. A checkpoint
/// can be replayed and branched after a restart, with no saved GPU resources.
struct FlightLog {
    private static let limit = 900_000
    private(set) var unlocked = false
    private(set) var earned: Set<PlanetID> = []
    private(set) var last: Data?
    private(set) var location = ""
    enum SaveIssue { case storage, conflict, tooLarge }
    private var pending: (take: Data?, location: String)?
    private var tooLarge = false
    var saveIssue: SaveIssue? {
        if pending != nil { return .storage }
        return tooLarge ? .tooLarge : nil
    }
    private var stamp: Stamp?
    private struct Stamp: Equatable {
        var beacon: PlanetID
        var secrets: Set<PlanetID>
        var trials: Int?
        var dawn: Bool
        init(_ flight: Flight) {
            beacon = flight.checkpoint
            secrets = flight.secrets
            trials = flight.countermelody?.cleared.count
            dawn = flight.won && flight.dawn >= 1
        }
    }

    init() {}

    init(take: Data?, unlocked: Bool, location: String) {
        self.unlocked = unlocked
        guard let take, take.count <= Self.limit, !take.isEmpty,
              PlanetID.allCases.contains(where: { String(describing: $0).capitalized == location }) else { return }
        last = take
        self.location = location
    }

    /// Version one stored only the most recent flight. Recover its notes
    /// before a new route can replace it. New profiles keep the mask
    /// beside the take so launch no longer needs to replay the old route.
    init(profile: String?) {
        guard let profile, !profile.isEmpty, profile.utf8.count < 920_000 else { self.init(); return }
        let current = profile.hasPrefix("2\n")
        let lines = profile.split(separator: "\n", maxSplits: current ? 4 : 2, omittingEmptySubsequences: false)
        if current {
            guard lines.count == 5, let mask = UInt8(lines[2]), mask <= Flight.overtoneMask else {
                self.init()
                return
            }
            self.init(take: Data(lines[4].utf8), unlocked: lines[1] == "1", location: String(lines[3]))
            earned = Flight.notes(in: mask)
        } else {
            guard lines.count == 3, lines[0] == "0" || lines[0] == "1" else { self.init(); return }
            self.init(take: Data(lines[2].utf8), unlocked: lines[0] == "1", location: String(lines[1]))
            if let last, let take = try? FlightArchive.read(last), take.controls.count < 12_000 {
                let previous = World(clock: .init(.manual)) { SolarSystem() }
                if (try? previous.load(take)) != nil {
                    previous.seek(to: take.duration)
                    earned = previous.state.secrets
                }
            }
        }
    }

    var profile: String {
        var body = "2\n" + (unlocked ? "1" : "0") + "\n" + String(Flight.mask(for: earned)) + "\n"
        body += location + "\n"
        if let last { body += String(decoding: last, as: UTF8.self) }
        return body
    }

    func opening(trials: Bool, encore: Bool = false) -> FlightInput {
        FlightInput(encore: encore && !trials, countermelody: trials ? true : nil,
                    overtones: earned.isEmpty ? nil : Flight.mask(for: earned))
    }

    mutating func start(_ world: Expedition, guided: Bool, trials: Bool, settings: [FlightTuning] = []) {
        world.restore(Flight())
        if !guided {
            if trials || !earned.isEmpty { world.advance(opening(trials: trials)) }
            // Opening adjustments are part of this take. Resume and Theater
            // restore those inputs, and a guided tour has its own recording.
            for change in settings { world.advance(FlightInput(tune: change)) }
        }
        begin(world.state)
    }

    mutating func begin(_ state: Flight) {
        stamp = Stamp(state)
        pending = nil
        tooLarge = false
    }

    /// Called only for live play. A tour or a detached replay should never
    /// replace the user's route, even when it passes a later beacon.
    mutating func capture(_ world: Expedition, watching: Bool, save: (FlightLog) -> Bool = { _ in true }) -> Bool {
        let state = world.state
        let current = Stamp(state)
        guard stamp != current else { return false }
        stamp = current
        let live = !watching && world.tick == world.recording.duration && world.tick > 0
        let before = earned
        if live { earned.formUnion(current.secrets) }
        let changed = current.dawn && !unlocked || before != earned
        if current.dawn { unlocked = true }
        guard live || changed else { return false }
        if live, let value = try? FlightArchive(world.recording).data(preferring: Self.limit),
           value.count <= Self.limit {
            tooLarge = false
            pending = (value, String(describing: current.beacon).capitalized)
        } else {
            // A tour can unlock trials, and a long flight can earn notes.
            // Save those changes alongside the last confirmed checkpoint.
            tooLarge = live
            pending = changed ? (last, location) : nil
        }
        retry(save: save)
        return true
    }

    /// Retry the failed checkpoint exactly, even if the pilot has moved on.
    /// Continue must always match the last successful write.
    mutating func retry(save: (FlightLog) -> Bool) {
        guard let pending else { return }
        var next = self
        next.last = pending.take
        next.location = pending.location
        next.pending = nil
        if save(next) { self = next }
    }

    mutating func resume(_ world: Expedition) throws {
        guard let last else { throw RecordingError.incompatible }
        let take = try FlightArchive.read(last)
        guard take.duration > 0 else { throw RecordingError.incompatible }
        try world.load(take)
        world.seek(to: take.duration)
        begin(world.state)
    }
}
