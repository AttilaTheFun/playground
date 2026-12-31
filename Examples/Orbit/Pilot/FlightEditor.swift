import Foundation
import Observation

/// A slider writes controller events, never world state. Coalesce changes to
/// one property during a tick, but keep a full drag as one Undo operation.
@MainActor @Observable final class FlightEditor {
    var visible = false {
        didSet { if !visible { focused = false } }
    }
    var planet: PlanetID = .meadow
    var traveler = false {
        didSet { if traveler { focused = false } }
    }
    var focused = false
    @ObservationIgnored var layout: FocusLayout?
    @ObservationIgnored private var yaw: Float = 0.45
    @ObservationIgnored private var elevation: Float = 0.31
    private var values = Flight()
    private var undo: [FlightTuning] = []
    private var redo: [FlightTuning] = []
    @ObservationIgnored private var pending: [FlightTuning] = []
    @ObservationIgnored private var drag: FlightTuning?
    @ObservationIgnored private var editing = false

    func reset() {
        visible = false
        yaw = 0.45
        elevation = 0.31
        pending.removeAll()
        undo.removeAll()
        redo.removeAll()
        editing = false
        drag = nil
    }

    func show(_ f: Flight) {
        if let ground = f.ground { planet = ground }
        synchronize(f)
        visible = true
    }

    func turnModel(_ delta: SIMD2<Float>) {
        guard focused, delta.x.isFinite, delta.y.isFinite else { return }
        yaw = (yaw - delta.x * 0.012).truncatingRemainder(dividingBy: 2 * .pi)
        elevation = max(0.14, min(1.1, elevation + delta.y * 0.009))
    }

    func model(_ f: Flight, width: Int, height: Int) -> PlanetFocus? {
        guard focused, let viewport = layout?.pixels(width: width, height: height) else { return nil }
        return PlanetFocus(f.planet(planet), viewport: viewport, yaw: yaw, elevation: elevation)
    }

    /// Retain changes awaiting their simulation tick, including when paused.
    func synchronize(_ f: Flight) {
        end()
        values = f
        for tuning in pending { values.apply(tuning) }
    }

    enum SettingsIssue: LocalizedError, Equatable {
        case dragging, pending, stale, defaults

        var errorDescription: String? {
            switch self {
            case .dragging: "Finish adjusting the slider before saving."
            case .pending: "Wait for your adjustments to take effect. Resume the flight first if paused."
            case .stale: "The flight settings changed. Reopen the inspector and try again."
            case .defaults: "This flight uses the defaults. Adjust a planet or the traveler first."
            }
        }
    }

    /// Take one snapshot at the save gesture. Never drain the input queue
    /// or export a value the simulation hasn't applied yet.
    func openingSettings(for flight: Flight) throws -> Data {
        guard !editing else { throw SettingsIssue.dragging }
        guard pending.isEmpty else { throw SettingsIssue.pending }
        let changes = flight.adjustments
        guard changes == values.adjustments else { throw SettingsIssue.stale }
        guard !changes.isEmpty else { throw SettingsIssue.defaults }
        return Data(OrbitOpeningSettings.source(for: changes).utf8)
    }

    var canUndo: Bool { !undo.isEmpty }
    var canRedo: Bool { !redo.isEmpty }

    func action() -> FlightTuning? { pending.isEmpty ? nil : pending.removeFirst() }

    func read(_ key: FlightTuning.Property) -> Float { values.value(for: key, planet: planet) }

    private func write(_ tuning: FlightTuning) {
        values.apply(tuning)
        if let previous = pending.last, previous.planet == tuning.planet, previous.property == tuning.property {
            pending[pending.count - 1] = tuning
        } else {
            pending.append(tuning)
        }
    }

    func begin(_ key: FlightTuning.Property) {
        if !editing { drag = FlightTuning(property: key, value: read(key), planet: planet) }
        editing = true
    }

    func end() {
        if let drag, drag.value != values.value(for: drag.property, planet: drag.planet) {
            undo.append(drag)
            redo.removeAll()
        }
        drag = nil
        editing = false
    }

    func adjust(_ key: FlightTuning.Property, value: Float) {
        guard value.isFinite, key != .orbitRadius || planet != .eclipse else { return }
        let value = min(key.range.upperBound, max(key.range.lowerBound, value))
        guard read(key) != value else { return }
        let single = !editing
        if single { begin(key) }
        write(.init(property: key, value: value, planet: planet))
        if single { end() }
    }

    func applyHistory(back: Bool) {
        end()
        guard let change = back ? undo.popLast() : redo.popLast() else { return }
        var previous = change
        previous.value = values.value(for: change.property, planet: change.planet)
        if back { redo.append(previous) } else { undo.append(previous) }
        planet = change.planet
        traveler = !change.property.perPlanet
        write(change)
    }
}
