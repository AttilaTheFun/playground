import Foundation

/// Opt an editable Swift model into the mounting plate editor.
/// Dimensions are expressed in millimetres.
public protocol FabricationPart {}

/// A validated flat plate, with four matching through holes or a solid face.
/// Source literals are retained so editing one dimension never rewrites another.
public struct FabricationDesign: Equatable, Sendable {
    public enum Dimension: String, CaseIterable, Sendable {
        case width, height, thickness, cornerRadius, holeDiameter, holeInset

        public var label: String {
            switch self {
            case .width: "Width"
            case .height: "Height"
            case .thickness: "Thickness"
            case .cornerRadius: "Corner radius"
            case .holeDiameter: "Hole diameter"
            case .holeInset: "Hole inset"
            }
        }

        public var range: ClosedRange<Double> {
            switch self {
            case .width, .height: 20...400
            case .thickness: 0.5...40
            case .cornerRadius: 0...40
            case .holeDiameter: 0...30
            case .holeInset: 1...120
            }
        }

        fileprivate var initial: Double {
            switch self {
            case .width: 100
            case .height: 64
            case .thickness: 5
            case .cornerRadius: 8
            case .holeDiameter: 5.5
            case .holeInset: 10
            }
        }
    }

    public static let sampleDeclaration: String = {
        let fields = Dimension.allCases.map { field in
            let bounds = "\(field.range.lowerBound)...\(field.range.upperBound)"
            return "    @Editable(\"\(field.label) (mm)\", range: \(bounds)) var \(field.rawValue): Double = \(field.initial)"
        }
        return """
        import ShakerEditor
        import ShakerMedia

        @Editable
        struct MountingPlate: FabricationPart {
        \(fields.joined(separator: "\n"))
        }

        #Editor("Mounting Plate") { MountingPlate() }

        """
    }()

    public let values: [String: String]
    private let dimensions: [Dimension: Double]

    public subscript(_ dimension: Dimension) -> Double { dimensions[dimension]! }

    public init?(values: [String: String]) {
        guard case .success(let dimensions) = Self.check(values) else { return nil }
        self.values = values
        self.dimensions = dimensions
    }

    public static func validationMessage(for values: [String: String]) -> String? {
        if case .failure(let problem) = check(values) { return problem.message }
        return nil
    }

    private struct Problem: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    private static func check(_ values: [String: String]) -> Result<[Dimension: Double], Problem> {
        var result: [Dimension: Double] = [:]
        for field in Dimension.allCases {
            guard let literal = values[field.rawValue], literal.utf8.count <= 48,
                  let number = Double(literal), number.isFinite, field.range.contains(number) else {
                return .failure(Problem("\(field.label) must be \(field.range.lowerBound)–\(field.range.upperBound) mm."))
            }
            result[field] = number
        }
        guard result.count == values.count else {
            return .failure(Problem("Use the six mounting plate dimensions."))
        }
        let half = min(result[.width]!, result[.height]!) / 2
        let corner = result[.cornerRadius]!, inset = result[.holeInset]!, bore = result[.holeDiameter]! / 2
        guard corner == 0 || corner >= 0.1 else {
            return .failure(Problem("Use zero for square corners or a radius of at least 0.1 mm."))
        }
        guard corner <= half - 0.5 else {
            return .failure(Problem("Reduce the corner radius to leave at least 1 mm of straight edge."))
        }
        if bore > 0 {
            guard bore >= 0.25 else {
                return .failure(Problem("Use zero for a solid plate or a hole diameter of at least 0.5 mm."))
            }
            // Outside a corner arc's tangent points the closest edge lies on
            // the diagonal. Check the actual curved boundary, not just its box.
            let clearance = inset >= corner ? inset : corner - (corner - inset) * Double(2).squareRoot()
            guard clearance >= bore + 1 else {
                return .failure(Problem("Increase the inset or reduce the hole or corner size to leave 1 mm at the edge."))
            }
            guard inset + bore + 1 <= half else {
                return .failure(Problem("Reduce the inset or hole diameter to leave 2 mm between holes."))
            }
        }
        return .success(result)
    }

    /// Coordinates start at the lower-left corner of the bounding rectangle.
    public var holeCenters: [SIMD2<Double>] {
        guard self[.holeDiameter] > 0 else { return [] }
        let d = self[.holeInset], x = self[.width] - d, y = self[.height] - d
        return [[d, d], [x, d], [x, y], [d, y]]
    }

    /// Ideal volume before tessellating the arcs for STL.
    public var volume: Double {
        let corner = self[.cornerRadius], diameter = self[.holeDiameter]
        let area = self[.width] * self[.height] - (4 - .pi) * corner * corner - .pi * diameter * diameter
        return area * self[.thickness]
    }
}
