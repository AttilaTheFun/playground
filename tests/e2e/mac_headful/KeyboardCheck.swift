import AppKit
import Foundation

/// Exercise the hosted editor's own responder chain and menu equivalents.
/// No system-wide events, accessibility permission or dependency downloads.
@MainActor enum KeyboardCheck {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    enum Key {
        case reveal, quickOpen, left, right, up, down, enter, tab, four, five, seven

        var event: (UInt16, String, NSEvent.ModifierFlags) {
            switch self {
            case .reveal: (38, "J", [.command, .shift])
            case .quickOpen: (31, "O", [.command, .shift])
            case .left: (123, "\u{f702}", [.numericPad, .function])
            case .right: (124, "\u{f703}", [.numericPad, .function])
            case .up: (126, "\u{f700}", [.numericPad, .function])
            case .down: (125, "\u{f701}", [.numericPad, .function])
            case .enter: (36, "\r", [])
            case .tab: (48, "\t", [])
            case .four: (21, "4", [])
            case .five: (23, "5", [])
            case .seven: (26, "7", [])
            }
        }
    }

    static func press(_ key: Key, in window: NSWindow) throws {
        guard NSApp.keyWindow === window else { throw Failure("No key window for \(key)") }
        let (code, characters, flags) = key.event
        for kind in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
            else { throw Failure("Could not create \(key)") }
            if flags.contains(.command) {
                if kind == .keyUp { continue }
                guard let menu = NSApp.mainMenu else { throw Failure("Missing menu bar") }
                // SwiftUI builds menu items lazily. Ask for the same refresh as
                // opening the menu before checking the key and enabled state.
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                var handled = false
                for group in menu.items {
                    guard let submenu = group.submenu else { continue }
                    submenu.delegate?.menuNeedsUpdate?(submenu)
                    submenu.update()
                    if let index = submenu.items.firstIndex(where: {
                        $0.keyEquivalent == characters.lowercased() && $0.keyEquivalentModifierMask == flags
                            && !$0.isHidden && $0.isEnabled
                    }) {
                        submenu.performActionForItem(at: index)
                        handled = true
                        break
                    }
                }
                guard handled else { throw Failure("No enabled menu action for " + characters) }
            } else { NSApp.sendEvent(event) }
        }
    }

    private static func views<T: NSView>(_ type: T.Type, in root: NSView?) -> [T] {
        guard let root, !root.isHiddenOrHasHiddenAncestor else { return [] }
        if let result = root as? T { return [result] }
        return root.subviews.flatMap { views(type, in: $0) }
    }

    private static func editor(in window: NSWindow, containing needle: String) -> NSTextView? {
        views(NSTextView.self, in: window.contentView).first {
            $0.identifier?.rawValue == "shaker-source" && $0.string.contains(needle)
        }
    }

    private static func focusedList(in window: NSWindow) -> NSTableView? {
        guard NSApp.keyWindow === window else { return nil }
        var view = window.firstResponder as? NSView
        while let current = view {
            if let table = current as? NSTableView, table.selectedRow >= 0 { return table }
            view = current.superview
        }
        return nil
    }

    private static func wait<T>(_ step: String, in window: NSWindow,
                                for result: @MainActor () -> T?) async throws -> T {
        let deadline = ContinuousClock.now + .seconds(8)
        repeat {
            if let value = result() { return value }
            try await Task.sleep(for: .milliseconds(60))
        } while ContinuousClock.now < deadline
        let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
        let tables = views(NSTableView.self, in: window.contentView).map { "\($0.selectedRow)/\($0.numberOfRows)" }
        throw Failure("Keyboard check failed at \(step). First responder \(responder), selections \(tables)")
    }

    /// Start with an editor in Content. Set focus only here. Every subsequent
    /// movement must work through the actual responder left by the last key.
    static func exercise(mark: @MainActor (String) -> Void) async throws {
        let entry = "struct Game2048App"
        let helper = "struct Game2048Screen"
        let manifest = "let package = Package("
        let windows = NSApp.windows.filter { $0.isVisible && editor(in: $0, containing: entry) != nil }
        guard windows.count == 1, let window = windows.first,
              let source = editor(in: window, containing: entry) else { throw Failure("Expected one 2048 source editor") }
        window.makeKeyAndOrderFront(nil)
        guard window.makeFirstResponder(source), window.firstResponder === source else {
            throw Failure("Could not focus the source editor")
        }
        try await Task.sleep(for: .milliseconds(350))
        mark("reveal source")
        try press(.reveal, in: window)
        let list = try await wait("Reveal from Content", in: window) { focusedList(in: window) }
        let responder = window.firstResponder

        enum Change { case previous, next, parent, expand, collapse }
        @MainActor func move(_ key: Key, _ change: Change, _ step: String, showing text: String) async throws {
            mark("key " + step)
            let selected = list.selectedRow
            let count = list.numberOfRows
            try press(key, in: window)
            _ = try await wait(step, in: window) { () -> Bool? in
                guard window.firstResponder === responder, focusedList(in: window) === list,
                      editor(in: window, containing: text) != nil else { return nil }
                let changed = switch change {
                case .previous: list.selectedRow == selected - 1
                case .next: list.selectedRow == selected + 1
                case .parent: list.selectedRow < selected
                case .expand: list.selectedRow == selected && list.numberOfRows > count
                case .collapse: list.selectedRow == selected && list.numberOfRows < count
                }
                return changed ? true : nil
            }
        }

        try await move(.down, .next, "Game2048.swift", showing: helper)
        try await move(.up, .previous, "App.swift", showing: entry)
        for name in ["Game2048", "Sources", "Examples"] {
            try await move(.left, .parent, name, showing: entry)
            try await move(.left, .collapse, "collapse " + name, showing: entry)
        }
        try await move(.right, .expand, "expand Examples", showing: entry)
        try await move(.right, .next, "Package.swift", showing: manifest)
        try await move(.right, .expand, "expand manifest", showing: manifest)
        try await move(.right, .next, "dependency", showing: manifest)
        try await move(.right, .expand, "expand dependency", showing: manifest)
        try await move(.right, .next, "dependency product", showing: manifest)
        guard window.attachedSheet == nil else { throw Failure("Unexpected dependency sheet") }

        // Open a helper under the collapsed Sources folder from the sidebar.
        mark("open Quick Open")
        try press(.quickOpen, in: window)
        let sheet = try await wait("Quick Open", in: window) { window.attachedSheet }
        let field = try await wait("Quick Open query", in: sheet) { () -> NSTextView? in
            guard NSApp.keyWindow === sheet, let field = sheet.firstResponder as? NSTextView,
                  field.isFieldEditor, field.string.isEmpty else { return nil }
            return field
        }
        let path = "Sources/Game2048/Game2048.swift"
        mark("type Quick Open query")
        field.insertText(path, replacementRange: NSRange(location: 0, length: 0))
        _ = try await wait("one Quick Open result", in: sheet) {
            views(NSTableView.self, in: sheet.contentView).first { $0.numberOfRows == 1 && $0.selectedRow == 0 }
        }
        guard sheet.firstResponder === field, field.string == path else { throw Failure("Lost the query field") }
        mark("confirm Quick Open")
        try press(.enter, in: sheet)
        let revealed = try await wait("confirmed Quick Open", in: window) { () -> NSTableView? in
            guard window.attachedSheet == nil, editor(in: window, containing: helper) != nil else { return nil }
            return focusedList(in: window)
        }
        mark("arrow after Quick Open")
        let selected = revealed.selectedRow
        try press(.up, in: window)
        _ = try await wait("arrow immediately after Quick Open", in: window) { () -> NSTextView? in
            guard focusedList(in: window) === revealed, revealed.selectedRow == selected - 1 else { return nil }
            return editor(in: window, containing: entry)
        }
        print("Keyboard navigated files, folders, project and dependency products, then opened a helper and returned.")
    }
}
