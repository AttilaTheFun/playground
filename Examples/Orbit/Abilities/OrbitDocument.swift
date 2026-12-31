import Foundation

enum PlanetID: Int, CaseIterable, Codable, Sendable {
    case meadow, frost, tide, ember, chime, eclipse

    /// The same starting values drive both the simulator and the check
    /// for redundant settings in a downloaded document.
    var defaults: (gravity: Float, spin: Float, orbitRadius: Float, orbitPeriod: Float) {
        switch self {
        case .meadow: (9.81, 0.058, 0.8, 49)
        case .frost: (12, -0.12, 1.4, 29)
        case .tide: (9, 0.09, 1, 38)
        case .ember: (11, -0.08, 1, 43)
        case .chime: (10, 0.13, 1, 32)
        case .eclipse: (22, -0.22, 0, 60)
        }
    }
}

/// Inspector events travel with the controller sample. A movie therefore
/// has the same planetary fields and movement settings on replay.
struct FlightTuning: Codable, Equatable, Sendable {
    enum Property: String, CaseIterable, Codable, Sendable {
        case gravity, spin, orbitPeriod, orbitRadius, walkSpeed, jumpSpeed, steering, toolPower

        var perPlanet: Bool {
            switch self {
            case .gravity, .spin, .orbitPeriod, .orbitRadius: true
            case .walkSpeed, .jumpSpeed, .steering, .toolPower: false
            }
        }

        var range: ClosedRange<Float> {
            switch self {
            case .gravity: return 0...40
            case .spin: return -1.5...1.5
            case .orbitPeriod: return 8...180
            // Even the widest circles leave clearance between every pair.
            case .orbitRadius: return 0...2.5
            case .walkSpeed: return 1...12
            case .jumpSpeed: return 2...14
            case .steering: return 0...12
            case .toolPower: return 0...60
            }
        }

        func initial(on planet: PlanetID = .meadow) -> Float {
            switch self {
            case .gravity: planet.defaults.gravity
            case .spin: planet.defaults.spin
            case .orbitPeriod: planet.defaults.orbitPeriod
            case .orbitRadius: planet.defaults.orbitRadius
            case .walkSpeed: 5.8
            case .jumpSpeed: 5.2
            case .steering: 3.5
            case .toolPower: 20
            }
        }
    }

    var property: Property
    var value: Float
    var planet: PlanetID = .meadow

    fileprivate var valid: Bool {
        value.isFinite && property.range.contains(value) && (property.perPlanet || planet == .meadow)
            && (property != .orbitRadius || planet != .eclipse)
    }

    /// The order is part of the generated Swift file and the link.
    static func changes(_ read: (Property, PlanetID) -> Float?) -> [Self] {
        var result: [Self] = []
        for planet in PlanetID.allCases {
            for key in Property.allCases where key.perPlanet || planet == .meadow {
                if let value = read(key, planet), value != key.initial(on: planet) {
                    result.append(Self(property: key, value: value, planet: planet))
                }
            }
        }
        return result
    }
}

/// The link only describes the editable function and inspector changes.
/// It carries no progress, local files, assets or compiled code.
struct FlightRemix: Codable, Equatable {
    static let key = "#orbit1."
    private static let compactKey = "#orbit2."
    static let path = "Orbit/Abilities/Gravity.swift"
    static let symbol = "gravityV1"
    static let maxSize = 8192
    private static let linkLimit = 16_384
    var source: String
    var tuning: [FlightTuning]

    func fragment() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard valid, let data = try? encoder.encode(self) else { return nil }
        // Keep existing readers and links working whenever the JSON fits.
        // Only escaped text can overflow. Version 2 stores the original UTF-8
        // followed by a NUL (forbidden in source) and the tuning array as JSON.
        if let link = Self.link(Self.key, data) { return link }
        guard let settings = try? encoder.encode(tuning) else { return nil }
        var compact = Data(source.utf8)
        compact.append(0)
        compact.append(settings)
        return Self.link(Self.compactKey, compact)
    }

    private static func link(_ prefix: String, _ data: Data) -> String? {
        guard prefix.utf8.count + (data.count + 2) / 3 * 4 <= linkLimit else { return nil }
        return prefix + data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
    }

    static func read(_ value: String) -> Self? {
        let prefix = value.hasPrefix(compactKey) ? compactKey : key
        guard value.utf8.count <= linkLimit, value.hasPrefix(prefix) else { return nil }
        let encoded = value.dropFirst(prefix.count)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: encoded) else { return nil }
        if prefix == compactKey {
            guard let end = data.firstIndex(of: 0), (1...maxSize).contains(end) else { return nil }
            let bytes = data.prefix(end)
            let source = String(decoding: bytes, as: UTF8.self)
            guard source.utf8.elementsEqual(bytes),
                  let tuning = try? JSONDecoder().decode([FlightTuning].self, from: data.dropFirst(end + 1))
            else { return nil }
            let result = Self(source: source, tuning: tuning)
            // Require a valid remix, canonical metadata and a single spelling
            // of the payload. A short JSON link must still use version 1.
            return result.fragment() == value ? result : nil
        }
        guard let result = try? JSONDecoder().decode(Self.self, from: data), result.valid else { return nil }
        return result
    }

    fileprivate var validSource: Bool {
        !source.isEmpty && source.utf8.count <= Self.maxSize && !source.utf8.contains(0)
    }

    fileprivate var valid: Bool {
        guard validSource, tuning.count <= PlanetID.allCases.count * FlightTuning.Property.allCases.count else { return false }
        var seen = Set<String>()
        for change in tuning {
            guard change.valid,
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
    private static let maxSize = 4096
    let changes: [FlightTuning]

    /// The comparison copy describes exactly what the linked game will use.
    /// Anything else, including an edited comment, remains a visible edit.
    public static func read(from sources: [String: Data], comparingTo catalog: inout [String: String]) -> Self? {
        guard let original = catalog[path], let bytes = sources[path], bytes.count <= maxSize,
              !bytes.elementsEqual(original.utf8), let text = String(data: bytes, encoding: .utf8),
              bytes.elementsEqual(text.utf8), let opening = generated(text) else { return nil }
        catalog[path] = text
        return opening
    }

    fileprivate static func generated(_ text: String) -> Self? {
        guard text.utf8.count <= maxSize else { return nil }
        var entries: [FlightTuning] = []
        for line in text.split(separator: "\n") where line.contains(".init(") {
            let fields = line.split(separator: " ")
            guard fields.count == 6,
                  let key = FlightTuning.Property.allCases.first(where: { fields[1] == ".\($0.rawValue)," }),
                  let planet = PlanetID.allCases.first(where: { fields[5] == ".\($0))," }),
                  let value = Float(fields[3].dropLast()) else { return nil }
            let entry = FlightTuning(property: key, value: value, planet: planet)
            guard entry.valid else { return nil }
            entries.append(entry)
        }
        // Regeneration also checks order, duplicates, omitted defaults and
        // all surrounding bytes. This accepts the old empty generated list.
        let changes = FlightTuning.changes { property, planet in
            entries.first { $0.property == property && $0.planet == planet }?.value
        }
        guard source(for: changes).utf8.elementsEqual(text.utf8) else { return nil }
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

/// The web editor sees a complete Swift package. A link can carry one
/// function and its opening settings. Never silently drop other edits.
public enum OrbitDocument {
    public static let publishedAddress = "https://attilathefun.github.io/shaker/orbit/"

    /// A native review owns the saved Swift bytes, including files that
    /// don't go into the link. Creating it never executes the project.
    public struct Review: Sendable {
        public let gravity: Data
        public let settings: [String]
        public var length: Int { OrbitDocument.publishedAddress.utf8.count + fragment.utf8.count }
        private let fragment: String
        private let saved: [String: Data]

        public init(catalog: [String: String], sources: [String: Data]) throws {
            var files = [String: String]()
            for (path, bytes) in sources {
                let text = String(decoding: bytes, as: UTF8.self)
                guard text.utf8.elementsEqual(bytes) else { throw Issue("Check the UTF-8 in \(path).") }
                files[path] = text
            }

            let remix = try OrbitDocument.remix(catalog: catalog, sources: files)
            guard let encoded = remix.fragment() else { throw Issue("Shorten Gravity.swift and try again.") }
            fragment = encoded
            saved = sources
            gravity = Data(remix.source.utf8)
            settings = remix.tuning.map { change in
                let scope = change.property.perPlanet ? String(describing: change.planet).capitalized : "Traveler"
                return "\(scope) · \(change.property.rawValue) · \(change.value)"
            }
        }

        public func link(ifCurrent latest: Self) throws -> URL {
            guard saved == latest.saved, fragment == latest.fragment else {
                throw Issue("The saved project changed. Review it again to create a link.")
            }
            guard let url = URL(string: OrbitDocument.publishedAddress + fragment) else { throw Issue("Couldn’t create the Orbit link.") }
            return url
        }
    }

    private struct Issue: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static func originals(_ catalog: [String: String]) throws -> [String: String] {
        for path in ["Package.swift", FlightRemix.path, OrbitOpeningSettings.path] {
            guard catalog[path] != nil else { throw Issue("The Orbit catalog is missing \(path).") }
        }
        return catalog.filter { $0.key.hasSuffix(".swift") }
    }

    private static func validate(_ remix: FlightRemix) throws {
        if remix.fragment() != nil { return }
        guard remix.validSource else {
            throw Issue("Gravity.swift must contain 1 to \(FlightRemix.maxSize) UTF-8 bytes and no null characters.")
        }
        guard remix.valid else {
            throw Issue("The remix contains invalid or repeated inspector settings.")
        }
        throw Issue("The encoded link is too long. Shorten Gravity.swift or remove some inspector changes.")
    }

    static func sources(catalog: [String: String], remix: FlightRemix?) throws -> [String: String] {
        var files = try originals(catalog)
        guard let remix else { return files }
        try validate(remix)
        files[FlightRemix.path] = remix.source
        if !remix.tuning.isEmpty { files[OrbitOpeningSettings.path] = remix.setup }
        return files
    }

    // Apple and web exports differ only in the enclosing package name.
    // Derive the other exact manifest from the trusted catalog.
    private static func alternateManifest(_ original: String) -> String? {
        let native = "\nlet package = Package(\n    name: \"Orbit\",\n"
        let web = "\nlet package = Package(\n    name: \"Examples\",\n"
        for (from, to) in [(native, web), (web, native)] {
            if let range = original.range(of: from) {
                return original.replacingCharacters(in: range, with: to)
            }
        }
        return nil
    }

    static func remix(catalog: [String: String], sources: [String: String]) throws -> FlightRemix {
        let files = try originals(catalog)
        var result = FlightRemix(source: "", tuning: [])
        for path in files.keys.sorted() {
            // Swift dictionary lookup also matches canonically equivalent
            // Unicode. The actual names and source bytes must match the ZIP.
            guard let index = sources.index(forKey: path) else {
                throw Issue("Restore the missing \(path) before sharing this remix.")
            }
            let file = sources[index]
            guard file.key.utf8.elementsEqual(path.utf8) else {
                throw Issue("Restore the original spelling of \(path) before sharing this remix.")
            }
            if path == FlightRemix.path {
                result.source = file.value
            } else if let original = files[path], !original.utf8.elementsEqual(file.value.utf8) {
                if path == "Package.swift", alternateManifest(original)?.utf8.elementsEqual(file.value.utf8) == true {
                    continue
                }
                guard path == OrbitOpeningSettings.path else {
                    throw Issue("Orbit links cannot include edits to \(path).")
                }
                guard let settings = OrbitOpeningSettings.generated(file.value) else {
                    throw Issue("Restore OpeningSettings.swift or use the exact file generated by the Orbit inspector.")
                }
                result.tuning = settings.changes
            }
        }
        if let extra = sources.keys.filter({ files[$0] == nil }).min() {
            throw Issue("Orbit links cannot include the added file \(extra).")
        }
        try validate(result)
        return result
    }
}
