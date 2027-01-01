/// Fields appear in source order. Ordinary stored properties remain outside the inspector.
public protocol EditableModel {
    static var editableFields: [any EditableField<Self>] { get }
}

/// An inspector can open this existential to read or write the field without a string lookup or cast.
public protocol EditableField<Model> {
    associatedtype Model
    associatedtype Value

    var name: String { get }
    var label: String? { get }
    var keyPath: WritableKeyPath<Model, Value> { get }
    var defaultValue: Value { get }
    var range: ClosedRange<Double>? { get }
}

public extension EditableField {
    /// Optional presentation text. Source edits and permissions always use the Swift name.
    var label: String? { nil }
}

public struct EditableProperty<Model, Value>: EditableField {
    public let name: String
    public let label: String?
    public let keyPath: WritableKeyPath<Model, Value>
    public let defaultValue: Value
    public let range: ClosedRange<Double>?

    public init(
        _ name: String, keyPath: WritableKeyPath<Model, Value>,
        defaultValue: Value, range: ClosedRange<Double>? = nil
    ) {
        self.init(name, keyPath: keyPath, defaultValue: defaultValue, range: range, label: nil)
    }

    public init(
        _ name: String, keyPath: WritableKeyPath<Model, Value>,
        defaultValue: Value, range: ClosedRange<Double>? = nil, label: String?
    ) {
        self.name = name
        self.label = label
        self.keyPath = keyPath
        self.defaultValue = defaultValue
        self.range = range
    }
}
