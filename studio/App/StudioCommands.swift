#if os(macOS)
import SwiftUI

struct StudioActions {
    let open, save, export, inspector, library, undo, redo: @MainActor () -> Void
    let canUndo, canRedo: Bool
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
        CommandMenu("Scene") {
          Group {
            Button("Open Scene…") { actions?.open() }.keyboardShortcut("o")
            Button("Save Version") { actions?.save() }.keyboardShortcut("s")
            Button("Export…") { actions?.export() }.keyboardShortcut("e", modifiers: [.command, .shift])
            Divider()
            Button("Undo Scene Edit") { actions?.undo() }.disabled(actions?.canUndo != true)
                .keyboardShortcut("z", modifiers: [.command, .option])
            Button("Redo Scene Edit") { actions?.redo() }.disabled(actions?.canRedo != true)
                .keyboardShortcut("z", modifiers: [.command, .option, .shift])
            Divider()
            Button("Asset Library…") { actions?.library() }.keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Toggle Inspector") { actions?.inspector() }.keyboardShortcut("i", modifiers: [.command, .option])
          }.disabled(actions == nil)
        }
    }
}
#endif
