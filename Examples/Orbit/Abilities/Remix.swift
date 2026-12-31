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
        tuning = Self.changes(from: state)
    }

    fileprivate static func changes(from state: Flight) -> [FlightTuning] {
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
        return changes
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
    var setup: String { OrbitOpeningSettings.source(for: tuning) }
}

/// Shaker runs a linked copy of Orbit. Accept only the exact file that the
/// browser would generate, without compiling or evaluating project text.
public struct OrbitOpeningSettings: Equatable, Sendable {
    public static let path = "Orbit/Abilities/OpeningSettings.swift"
    let changes: [FlightTuning]

    /// The comparison copy describes exactly what the linked game will use.
    /// Anything else, including an edited comment, remains a visible edit.
    public static func read(from sources: [String: Data], comparingTo catalog: inout [String: String]) -> Self? {
        guard let original = catalog[path], let bytes = sources[path], bytes.count <= 4096,
              !bytes.elementsEqual(original.utf8), let text = String(data: bytes, encoding: .utf8) else { return nil }
        var state = Flight()
        for line in text.split(separator: "\n") where line.contains(".init(") {
            let fields = line.split(separator: " ")
            guard fields.count == 6,
                  let key = FlightTuning.Property.allCases.first(where: { fields[1] == ".\($0.rawValue)," }),
                  let planet = PlanetID.allCases.first(where: { fields[5] == ".\($0))," }),
                  key.perPlanet || planet == .meadow, let value = Float(fields[3].dropLast()),
                  value.isFinite, key.range.contains(value) else { return nil }
            state.apply(.init(property: key, value: value, planet: planet))
        }
        // Regeneration also checks order, duplicates, omitted defaults and
        // all surrounding bytes. This accepts the old empty generated list.
        let changes = FlightRemix.changes(from: state)
        guard source(for: changes).utf8.elementsEqual(bytes) else { return nil }
        catalog[path] = text
        return Self(changes: changes)
    }

    fileprivate static func source(for tuning: [FlightTuning]) -> String {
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
