import ShakerScene

/// A typed snapshot. The compiled function sees values, never a reference
/// to the inspector or a mutable scene.
public struct FinishInputs: Equatable, Codable, Sendable, SystemModifier {
    public static let type = "Shaker.FinishInputs"
    @SceneInput("weight", "Weight", 0.01...10, unit: "kg") public var weight: Float = 0.65
    @SceneInput("weathering", "Weathering", 0...1, unit: "") public var weathering: Float = 0.48

    public init(weight: Float = 0.65, weathering: Float = 0.48) {
        self.weight = weight
        self.weathering = weathering
    }
    public init?(node: Node) {
        guard let data = node.component(Self.type),
            let w = data["weight"], let t = data["weathering"]
        else { return nil }
        self.init(weight: w, weathering: t)
        guard data == component, valid else { return nil }
    }
    public var component: Component { Component(Self.type, [$weight, $weathering]) }
    public var valid: Bool { $weight.accepts(weight) && $weathering.accepts(weathering) }
}
