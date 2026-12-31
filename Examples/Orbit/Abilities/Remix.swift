extension FlightRemix {
    init(source: String, state: Flight) {
        self.init(source: source, tuning: FlightTuning.changes { state.value(for: $0, planet: $1) })
    }
}
