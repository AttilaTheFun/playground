import Foundation

/// Marks a source model that represents the two-pin indicator layout.
public protocol CircuitLayout {}

/// A single-sided placement study in millimetres. The two-terminal parts
/// have a fixed series topology. Routing follows the component centres.
/// This model checks geometry only, not electrical or fabrication rules.
public struct CircuitDesign: Equatable, Sendable {
    public enum Part: String, Sendable, CaseIterable {
        case connector = "J1", resistor = "R1", led = "D1"

        public var title: String {
            switch self {
            case .connector: "Signal input"
            case .resistor: "Series resistor"
            case .led: "Indicator LED"
            }
        }

        public var xField: String { rawValue.lowercased() + "X" }
        public var yField: String { rawValue.lowercased() + "Y" }
    }

    public struct Point: Equatable, Sendable {
        public let x, y: Double

        public init(_ x: Double, _ y: Double) {
            self.x = x
            self.y = y
        }
    }

    public struct Component: Equatable, Sendable {
        public let part: Part
        public let value: String
        public let center: Point
        public let width, height: Double
        public let first, second: Point
    }

    public struct Trace: Equatable, Sendable {
        public let name: String
        public let from, to: String
        public let route: [Point]

        public var length: Double {
            zip(route, route.dropFirst()).reduce(0) { $0 + abs($1.0.x - $1.1.x) + abs($1.0.y - $1.1.y) }
        }
    }

    private struct Parameter: Sendable {
        let key, label: String
        let initial: Int
        let range: ClosedRange<Int>

        init(_ key: String, _ label: String, _ initial: Int, _ range: ClosedRange<Int>) {
            self.key = key
            self.label = label
            self.initial = initial
            self.range = range
        }
    }

    private static let parameters: [Parameter] = [
        .init("width", "Width (mm)", 54, 30...80),
        .init("height", "Height (mm)", 32, 20...48),
        .init("traceMicrons", "Trace width (µm)", 800, 250...1500),
        .init("returnY", "Return track Y (mm)", 26, 1...47),
        .init("j1X", "J1 X (mm)", 8, 0...80), .init("j1Y", "J1 Y (mm)", 16, 0...48),
        .init("r1X", "R1 X (mm)", 26, 0...80), .init("r1Y", "R1 Y (mm)", 10, 0...48),
        .init("d1X", "D1 X (mm)", 45, 0...80), .init("d1Y", "D1 Y (mm)", 16, 0...48),
        .init("ohms", "Resistance (Ω)", 470, 100...10000),
    ]
    private static let names = [
        ("signal", "Input net", "SIGNAL"), ("drive", "LED net", "LED_A"), ("ground", "Return net", "GND"),
    ]
    public static let colors = ["Green", "Amber", "Red", "Blue"]

    /// Stored defaults support both zero-argument construction and selective
    /// overrides. Only the fixed schema below contributes to Swift source.
    public static let sampleDeclaration: String = {
        var lines = ["import ShakerEditor", "import ShakerMedia", "", "@Editable struct IndicatorBoard: CircuitLayout {"]
        for p in parameters {
            lines.append("    @Editable(\"\(p.label)\", range: \(p.range)) var \(p.key): Int = \(p.initial)")
        }
        for (key, label, value) in names {
            lines.append("    @Editable(\"\(label)\") var \(key): String = \"\(value)\"")
        }
        lines += ["    @Editable(\"LED color\") var color: String = \"Green\"", "}", "",
                  "#Editor(\"Signal Indicator\") { IndicatorBoard() }", ""]
        return lines.joined(separator: "\n")
    }()

    public let values: [String: String]

    public init() {
        var values = Dictionary(uniqueKeysWithValues: Self.parameters.map { ($0.key, String($0.initial)) })
        for (key, _, value) in Self.names { values[key] = value }
        values["color"] = "Green"
        self.values = values
    }

    /// Preserve the spelling of every supplied literal so a placement edit
    /// never changes a different property in the host's source comparison.
    public init?(values: [String: String]) {
        guard Self.validationMessage(for: values) == nil else { return nil }
        self.values = values
    }

    /// Invalid placements remain editable. Only unsupported field data
    /// requires a repair in Swift or the general inspector.
    public static func validationMessage(for values: [String: String]) -> String? {
        for p in parameters {
            guard let raw = values[p.key], raw.utf8.count <= 16, let n = Int(raw), p.range.contains(n) else {
                return "Set \(p.key) to a whole number in \(p.range)."
            }
        }
        for (key, _, _) in names {
            guard let raw = values[key], (1...16).contains(raw.utf8.count),
                  raw.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                      (48...57).contains($0) || $0 == 95 || $0 == 45 }),
                  let start = raw.first, start.isLetter else {
                return "Start \(key) with a letter. Use up to 16 ASCII letters, digits, underscores or hyphens."
            }
        }
        guard let color = values["color"], colors.contains(color) else {
            return "Set color to Green, Amber, Red or Blue."
        }
        guard values.count == parameters.count + names.count + 1 else {
            return "Use the indicator board fields from the circuit template."
        }
        return nil
    }

    public func changing(_ field: String, to value: String) -> Self? {
        var replacement = values
        replacement[field] = value
        return Self(values: replacement)
    }

    public func moving(_ part: Part, x: Int, y: Int) -> Self? {
        var replacement = values
        if Int(values[part.xField] ?? "") != x { replacement[part.xField] = String(x) }
        if Int(values[part.yField] ?? "") != y { replacement[part.yField] = String(y) }
        return Self(values: replacement)
    }

    public static func range(for field: String) -> ClosedRange<Int>? {
        parameters.first { $0.key == field }?.range
    }

    public var width: Double { number("width") }
    public var height: Double { number("height") }
    public var traceWidth: Double { number("traceMicrons") / 1000 }
    public var color: String { values["color"] ?? "Green" }
    public var components: [Component] { Part.allCases.map(component) }

    private func number(_ key: String) -> Double { Double(Int(values[key] ?? "") ?? 0) }

    public func component(_ part: Part) -> Component {
        let x = number(part.xField), y = number(part.yField)
        switch part {
        case .connector:
            return Component(part: part, value: "2 pin", center: Point(x, y), width: 6, height: 9,
                             first: Point(x, y - 2), second: Point(x, y + 2))
        case .resistor:
            return Component(part: part, value: (values["ohms"] ?? "") + " Ω", center: Point(x, y), width: 13, height: 4,
                             first: Point(x - 5, y), second: Point(x + 5, y))
        case .led:
            return Component(part: part, value: color, center: Point(x, y), width: 6, height: 6,
                             first: Point(x, y - 1.5), second: Point(x, y + 1.5))
        }
    }

    public var traces: [Trace] {
        let j = component(.connector), r = component(.resistor), d = component(.led)
        let row = number("returnY")
        return [
            Trace(name: values["signal"] ?? "", from: "J1.1", to: "R1.1",
                  route: [j.first, Point(j.first.x, r.first.y), r.first]),
            Trace(name: values["drive"] ?? "", from: "R1.2", to: "D1.A",
                  route: [r.second, Point(d.first.x, r.second.y), d.first]),
            Trace(name: values["ground"] ?? "", from: "D1.K", to: "J1.2",
                  route: [d.second, Point(d.second.x, row), Point(j.second.x, row), j.second]),
        ]
    }
}
