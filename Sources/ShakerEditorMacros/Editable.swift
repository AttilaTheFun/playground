import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

struct Property {
    let name: TokenSyntax
    let type: TypeSyntax

    init(_ declaration: some DeclSyntaxProtocol, attribute: AttributeSyntax, storedDefault: Bool = false) throws {
        guard let variable = declaration.as(VariableDeclSyntax.self),
            variable.bindingSpecifier.tokenKind == .keyword(.var),
            !variable.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }),
            variable.bindings.count == 1, let binding = variable.bindings.first,
            binding.accessorBlock == nil, (binding.initializer != nil) == storedDefault,
            let identifier = binding.pattern.as(IdentifierPatternSyntax.self),
            let annotation = binding.typeAnnotation
        else {
            let expected = storedDefault ? "an initializer" : "no initializer"
            throw MacroExpansionErrorMessage(
                "@\(attribute.attributeName.trimmed) requires a single instance var with a type and \(expected)")
        }
        name = identifier.identifier.trimmed
        type = annotation.type.trimmed
    }
}

extension StructDeclSyntax {
    var memberAccess: String {
        modifiers.first { ["public", "package"].contains($0.name.text) }.map { $0.name.text + " " } ?? ""
    }
}

private extension AttributeSyntax {
    var editableValue: ExprSyntax? {
        guard case .argumentList(let arguments) = self.arguments else { return nil }
        return arguments.first(where: { $0.label?.text == "value" })?.expression
    }
}

/// Swift resolves #Editor arguments before it can look up generated initializers.
/// An explicit property initializer also gives the memberwise argument a default.
struct EditablePropertyMacro: PeerMacro, AccessorMacro {
    static func expansion(
        of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let property = try Property(declaration, attribute: node, storedDefault: node.editableValue == nil)
        if let value = node.editableValue {
            return ["private var _\(property.name): \(property.type) = \(value)"]
        }
        return ["private var _\(property.name): \(property.type)"]
    }

    static func expansion(
        of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AccessorDeclSyntax] {
        let name = try Property(declaration, attribute: node, storedDefault: node.editableValue == nil).name
        return [
            "@storageRestrictions(initializes: _\(name)) init(initialValue) { _\(name) = initialValue }",
            "get { _\(name) }",
            "set { _\(name) = newValue }",
        ]
    }
}

struct EditableModelMacro: ExtensionMacro {
    static func expansion(
        of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard let model = declaration.as(StructDeclSyntax.self) else {
            throw MacroExpansionErrorMessage("@Editable requires a struct")
        }
        var parameters = [String]()
        var assignments = [String]()
        var fields = [String]()
        for member in model.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                let marker = variable.attributes.compactMap({ $0.as(AttributeSyntax.self) }).first(where: {
                    ["Editable", "ShakerEditor.Editable"].contains($0.attributeName.trimmedDescription)
                }),
                case .argumentList(let arguments) = marker.arguments
            else { continue }

            let supplied = marker.editableValue
            guard let value = supplied ?? variable.bindings.first?.initializer?.value,
                  let property = try? Property(variable, attribute: marker, storedDefault: supplied == nil)
            else { continue }

            let name = property.name.text
            let label = arguments.first(where: { $0.label == nil })?.expression.trimmedDescription
            let range = arguments.first(where: { $0.label?.text == "range" })?.expression.trimmedDescription
            // An omitted override keeps the stored default. A distinct signature also keeps
            // the synthesized memberwise initializer available to same-module #Editor sites.
            parameters.append("\(name): (\(property.type))? = nil")
            assignments.append("if let \(name) { self.\(name) = \(name) }")
            fields.append("""
                ShakerEditor.EditableProperty<Self, \(property.type)>(
                    "\(name)", keyPath: \\Self.\(name), defaultValue: \(value.trimmed),
                    range: \(range ?? "nil"), label: \(label ?? "nil"))
                """)
        }
        guard !fields.isEmpty else {
            throw MacroExpansionErrorMessage("Mark at least one property with @Editable and supply its default")
        }
        let conformance = protocols.isEmpty ? "" : ": ShakerEditor.EditableModel"
        return [try ExtensionDeclSyntax("extension \(type)\(raw: conformance)") {
            """
            \(raw: model.memberAccess)init(\(raw: parameters.joined(separator: ", "))) {
                \(raw: assignments.joined(separator: "\n"))
            }
            """
            """
            \(raw: model.memberAccess)static var editableFields: [any ShakerEditor.EditableField<Self>] {
                [\(raw: fields.joined(separator: ",\n"))]
            }
            """
        }]
    }
}
