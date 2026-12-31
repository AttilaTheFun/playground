extension FlightRemix {
    init(source: String, state: Flight) {
        self.init(source: source, tuning: state.adjustments)
    }
}

extension Flight {
    var adjustments: [FlightTuning] {
        FlightTuning.changes { value(for: $0, planet: $1) }
    }
}
