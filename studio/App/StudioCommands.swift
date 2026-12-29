#if os(macOS)
import SwiftUI

struct StudioActions {
    let open, save, export, inspector, library, undo, redo: @MainActor () -> Void
    let canUndo, canRedo, editingSwift: Bool
}

private struct StudioCommandKey: FocusedValueKey { typealias Value = StudioActions }

extension FocusedValues {
    var studioCommands: StudioActions? {
        get { self[StudioCommandKey.self] }
        set { self[StudioCommandKey.self] = newValue }
    }
}

public struct StudioCommands: Commands {
    @FocusedValue(\.studioCommands) private var actions

    public init() {}

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            if let actions {
                Button("Open Scene…", action: actions.open).keyboardShortcut("o")
            }
        }
        CommandGroup(after: .saveItem) {
            if let actions {
                Button("Save Version", action: actions.save).keyboardShortcut("s")
                Button("Export Scene…", action: actions.export).keyboardShortcut("e", modifiers: [.command, .shift])
            }
        }
        if let actions, !actions.editingSwift {
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Scene Edit", action: actions.undo).disabled(!actions.canUndo)
                    .keyboardShortcut("z")
                Button("Redo Scene Edit", action: actions.redo).disabled(!actions.canRedo)
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
        }
        CommandGroup(after: .sidebar) {
            if let actions {
                Button("Asset Library…", action: actions.library).keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Toggle Inspector", action: actions.inspector).keyboardShortcut("i", modifiers: [.command, .option])
            }
        }
    }
}
#endif
