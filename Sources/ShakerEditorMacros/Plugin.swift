import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main
struct ShakerEditorPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        EditableModelMacro.self, EditablePropertyMacro.self, EditingMacro.self, EditorMacro.self,
    ]
}
