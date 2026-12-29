/// One evaluation owns its inputs. A local @Editable registers its metadata
/// on construction, before the user's model reads the wrapped value.
public final class SceneInputs {
    private let values: [String: Float]
    private var fields: [Field] = []
    private var ids = Set<String>()
    private var failure: SceneError?
    private init(_ values: [String: Float]) {
        self.values = values
    }

    public static func evaluate(_ make: () throws -> Scene, values: [String: Float] = [:]) throws -> Scene {
        guard values.isEmpty else { throw SceneError.invalidField("inputs") }
        return try make()
    }

    public static func evaluate(_ make: (SceneInputs) throws -> Scene, values: [String: Float] = [:]) throws
        -> Scene
    {
        let inputs = SceneInputs(values)
        var scene = try make(inputs)
        if let failure = inputs.failure { throw failure }
        guard values.keys.allSatisfy(inputs.ids.contains) else { throw SceneError.invalidField("inputs") }
        scene.inputs = inputs.fields
        return scene
    }

    func register(_ field: Field) -> Float {
        guard fields.count < 128, Self.valid(field), ids.insert(field.id).inserted else {
            failure = .invalidField(field.id)
            return field.value
        }
        var current = field
        if let value = values[field.id] {
            guard field.accepts(value) else {
                failure = .invalidField(field.id)
                return field.value
            }
            current.value = value
        }
        fields.append(current)
        return current.value
    }

    static func valid(_ field: Field) -> Bool {
        !field.id.isEmpty && field.id.utf8.count <= 128 && field.label.utf8.count <= 256
            && field.unit.utf8.count <= 64 && field.minimum.isFinite && field.maximum.isFinite
            && (field.maximum - field.minimum).isFinite && field.step.isFinite && field.step >= 0
            && field.accepts(field.value)
    }
}
