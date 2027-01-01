import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

struct EditingMacro: AccessorMacro, PeerMacro {
    static func expansion(
        of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AccessorDeclSyntax] {
        let property = try Property(declaration, attribute: node)
        return [
            "get { $\(property.name).wrappedValue }",
            "nonmutating set { $\(property.name).wrappedValue = newValue }",
        ]
    }

    static func expansion(
        of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let property = try Property(declaration, attribute: node)
        guard let editor = context.lexicalContext.first?.as(StructDeclSyntax.self) else {
            throw MacroExpansionErrorMessage("@Editing requires a property in an editor struct")
        }
        return [
            "let $\(property.name): ShakerEditor.EditorBinding<\(property.type)>",
            """
            \(raw: editor.memberAccess)init(editing: ShakerEditor.EditorBinding<\(property.type)>) {
                self.$\(property.name) = editing
            }
            """,
        ]
    }
}

struct EditorMacro: DeclarationMacro {
    static func expansion(
        of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let closure = node.trailingClosure else {
            throw MacroExpansionErrorMessage("#Editor expects a trailing model factory closure")
        }
        let site = context.makeUniqueName("EditorSite")
        return [
            """
            private enum \(site) {
                @MainActor static let declaration = ShakerEditor.EditorDeclaration(\(node.arguments)) \(closure)
            }
            """
        ]
    }
}
