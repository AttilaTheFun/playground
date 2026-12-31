import Foundation

/// The link only describes the editable function and inspector changes.
/// It carries no progress, local files, assets or compiled code.
struct FlightRemix: Codable, Equatable {
    static let key = "#orbit1."
    static let path = "Orbit/Abilities/Gravity.swift"
    static let symbol = "gravityV1"
    static let maxSize = 8192
    var source: String
    var tuning: [FlightTuning]

    init(source: String, state: Flight) {
        self.source = source
        let defaults = Flight()
        var changes: [FlightTuning] = []
        for planet in PlanetID.allCases {
            for key in FlightTuning.Property.allCases {
                if planet != .meadow && !key.perPlanet { continue }
                let value = state.value(for: key, planet: planet)
                if defaults.value(for: key, planet: planet) != value {
                    changes.append(.init(property: key, value: value, planet: planet))
                }
            }
        }
        tuning = changes
    }

    func fragment() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard valid, let data = try? encoder.encode(self) else { return nil }
        let value = Self.key + data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
        return value.utf8.count <= 16_384 ? value : nil
    }

    static func read(_ value: String) -> Self? {
        guard value.hasPrefix(key), value.utf8.count <= 16_384 else { return nil }
        let encoded = value.dropFirst(key.count)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: encoded),
              let result = try? JSONDecoder().decode(Self.self, from: data), result.valid else { return nil }
        return result
    }

    private var valid: Bool {
        guard !source.isEmpty, source.utf8.count <= Self.maxSize, !source.utf8.contains(0),
              tuning.count <= PlanetID.allCases.count * FlightTuning.Property.allCases.count else { return false }
        var seen = Set<String>()
        for change in tuning {
            guard change.property.range.contains(change.value),
                  change.property.perPlanet || change.planet == .meadow,
                  seen.insert("\(change.planet.rawValue)/\(change.property.rawValue)").inserted else { return false }
        }
        return true
    }

    /// Export regular Swift, including the settings in play when the package was saved.
    var setup: String {
        let entries = tuning.map {
            "        .init(property: .\($0.property.rawValue), value: \($0.value), planet: .\($0.planet)),"
        }.joined(separator: "\n")
        return """
        // Recorded from the Orbit inspector. Each change becomes a replayable input.
        enum OpeningSettings {
            static let changes: [FlightTuning] = [
        \(entries)
            ]
        }

        """
    }
}

extension FlightTuning.Property {
    var perPlanet: Bool { self == .gravity || self == .spin || self == .orbitPeriod }
}
