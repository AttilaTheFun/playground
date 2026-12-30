import Foundation
import Observation

/// A slider writes controller events, never world state. Coalesce changes to
/// one property during a tick, but keep a full drag as one Undo operation.
@MainActor @Observable final class FlightEditor {
    var visible = false
    var planet: PlanetID = .meadow
    var traveler = false
    private var values = Flight()
    private var undo: [FlightTuning] = []
    private var redo: [FlightTuning] = []
    @ObservationIgnored private var pending: [FlightTuning] = []
    @ObservationIgnored private var drag: FlightTuning?
    @ObservationIgnored private var editing = false

    func reset() {
        visible = false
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

    /// Retain changes awaiting their simulation tick, including when paused.
    func synchronize(_ f: Flight) {
        end()
        values = f
        for tuning in pending { values.apply(tuning) }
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
        guard value.isFinite else { return }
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
        traveler = ![.gravity, .spin, .orbitPeriod].contains(change.property)
        write(change)
    }
}
