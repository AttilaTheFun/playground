/// Generate a typed initializer and metadata for each marked stored property.
@attached(extension, conformances: EditableModel, names: named(init), named(editableFields))
public macro Editable() = #externalMacro(module: "ShakerEditorMacros", type: "EditableModelMacro")

/// Supply the property's default value and optional inspector range.
/// Prefer a stored default for fields omitted in partial #Editor calls in the same target.
@attached(peer, names: prefixed(_))
@attached(accessor, names: named(init), named(get), named(set))
public macro Editable<Value>(value: Value, range: ClosedRange<Double>? = nil) =
    #externalMacro(module: "ShakerEditorMacros", type: "EditablePropertyMacro")

/// Mark a stored Swift default. The memberwise initializer can then omit this
/// field in partial #Editor calls in the same module as the model.
@attached(peer, names: prefixed(_))
@attached(accessor, names: named(init), named(get), named(set))
public macro Editable(range: ClosedRange<Double>?) =
    #externalMacro(module: "ShakerEditorMacros", type: "EditablePropertyMacro")

/// Use the given label in the inspector. The property name remains the field identity.
@attached(peer, names: prefixed(_))
@attached(accessor, names: named(init), named(get), named(set))
public macro Editable(_ label: String, range: ClosedRange<Double>? = nil) =
    #externalMacro(module: "ShakerEditorMacros", type: "EditablePropertyMacro")

/// Bind a custom editor's model to its source. Use `$planet.gravity` in a SwiftUI control.
@attached(accessor)
@attached(peer, names: prefixed(`$`), named(init))
public macro Editing() = #externalMacro(module: "ShakerEditorMacros", type: "EditingMacro")

/// Declare an independent editor site for a model constructed by the trailing closure.
@freestanding(declaration)
public macro Editor<Model>(_ name: String? = nil, _ makeModel: @MainActor () -> Model) =
    #externalMacro(module: "ShakerEditorMacros", type: "EditorMacro")

/// Associate a custom editor with this site. The editor must bind the factory's model type.
@freestanding(declaration)
public macro Editor<Custom: Editor>(
    _ name: String? = nil, using editor: Custom.Type, _ makeModel: @MainActor () -> Custom.Model
) = #externalMacro(module: "ShakerEditorMacros", type: "EditorMacro")
