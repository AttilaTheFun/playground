import ShakerEditorDescription

public extension EditableModel {
    /// Derive the same named fields used by the generated SwiftUI interface
    /// from the ordered key paths emitted by @Editable.
    static func toolSettings() throws -> [ToolSetting] {
        let fields = try editableFields.map { try setting($0) }
        try ToolSetting.check(fields)
        return fields
    }

    func toolValues() throws -> [String: String] {
        let settings = try Self.toolSettings()
        var result: [String: String] = [:]
        for field in Self.editableFields {
            result[field.name] = try value(of: field)
        }
        try ToolSetting.check(settings, values: result)
        return result
    }

    /// Return a new configuration, leaving every omitted property alone.
    /// Validation precedes all writes so a malformed draft cannot partially
    /// apply to the value.
    func configured(with settings: [String: String]) throws -> Self {
        let schema = try Self.toolSettings()
        try ToolSetting.check(schema, values: settings)
        var copy = self
        for field in Self.editableFields {
            if let text = settings[field.name] {
                try Self.set(text, for: field, in: &copy)
            }
        }
        return copy
    }

    private static func setting<F: EditableField>(_ field: F) throws -> ToolSetting where F.Model == Self {
        let kind: ToolSetting.Kind
        switch F.Value.self {
        case is String.Type: kind = .text
        case is Bool.Type: kind = .bool
        case is Int.Type, is UInt.Type: kind = .integer
        case is Float.Type, is Double.Type: kind = .number
        default: throw ToolSetting.Failure.invalidField
        }
        return try ToolSetting(name: field.name, label: field.label, kind: kind,
                               defaultValue: String(describing: field.defaultValue),
                               minimum: field.range?.lowerBound, maximum: field.range?.upperBound)
    }

    private func value<F: EditableField>(of field: F) throws -> String where F.Model == Self {
        String(describing: self[keyPath: field.keyPath])
    }

    private static func set<F: EditableField>(_ text: String, for field: F, in copy: inout Self) throws
        where F.Model == Self {
        let value: Any?
        switch F.Value.self {
        case is String.Type: value = text
        case is Bool.Type: value = Bool(text)
        case is Float.Type:
            guard let number = Float(text), number.isFinite else { throw ToolSetting.Failure.invalidValue }
            value = number
        case is Double.Type: value = Double(text)
        case is Int.Type: value = Int(text)
        case is UInt.Type: value = UInt(text)
        default: throw ToolSetting.Failure.invalidField
        }
        guard let typed = value as? F.Value else { throw ToolSetting.Failure.invalidValue }
        copy[keyPath: field.keyPath] = typed
    }
}
