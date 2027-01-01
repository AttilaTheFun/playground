import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct EditorLaunch: Sendable {
    let line: Int
    let name: String
    var preview = false
    let run: @MainActor @Sendable () -> Void
}

private enum LaunchKey: EnvironmentKey {
    static let defaultValue: [EditorLaunch] = []
}

extension EnvironmentValues {
    var editorLaunches: [EditorLaunch] {
        get { self[LaunchKey.self] }
        set { self[LaunchKey.self] = newValue }
    }
}

/// Use the text system’s laid-out position. Gutter controls scroll with the
/// document and stay aligned after wrapping, Dynamic Type and window resizing.
@MainActor final class EditorGutter: NSObject {
    #if os(macOS)
    private typealias Button = NSButton
    private typealias Text = NSTextView
    #else
    private typealias Button = UIButton
    private typealias Text = UITextView
    #endif
    private weak var view: Text?
    private var launches: [[EditorLaunch]] = []
    private var buttons: [Button] = []
    private var indices: [Int] = []

    @objc private func press(_ sender: Button) {
        guard buttons.contains(where: { $0 === sender }),
              launches.indices.contains(sender.tag), let first = launches[sender.tag].first else { return }
        let choices = launches[sender.tag]
        if choices.count == 1 { first.run(); return }
        #if os(macOS)
        let menu = NSMenu()
        for choice in choices {
            let item = menu.addItem(withTitle: choice.name, action: #selector(runItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice
        }
        menu.popUp(positioning: nil, at: NSPoint(x: sender.bounds.maxX, y: 0), in: sender)
        #endif
    }

    #if os(macOS)
    @objc private func runItem(_ sender: NSMenuItem) {
        (sender.representedObject as? EditorLaunch)?.run()
    }

    func install(_ launches: [EditorLaunch], in view: NSTextView) {
        if self.view !== view {
            NotificationCenter.default.removeObserver(self)
            view.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(layoutButtons),
                name: NSView.frameDidChangeNotification, object: view)
        }
        let inset: CGFloat = launches.isEmpty ? 8 : 31
        if view.textContainerInset.width != inset { view.textContainerInset = NSSize(width: inset, height: 12) }
        place(launches, in: view, text: view.string as NSString)
    }
    #else
    private var sizeObservation: NSKeyValueObservation?
    func install(_ launches: [EditorLaunch], in view: UITextView) {
        if self.view !== view {
            sizeObservation = view.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.layoutButtons() }
            }
        }
        let inset: CGFloat = launches.isEmpty ? 8 : 38
        if view.textContainerInset.left != inset { view.textContainerInset.left = inset }
        place(launches, in: view, text: (view.text ?? "") as NSString)
    }
    #endif

    private func place(_ points: [EditorLaunch], in view: Text, text: NSString) {
        self.view = view
        guard !points.isEmpty || !buttons.isEmpty else { return }
        // The editor toolbar remains available for additional declarations.
        let lines = Dictionary(grouping: points, by: \.line)
        launches = lines.keys.sorted().prefix(128).compactMap { lines[$0] }
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll(keepingCapacity: true)
        indices.removeAll(keepingCapacity: true)
        var line = 1, cursor = 0
        for (number, choices) in launches.enumerated() {
            guard let point = choices.first else { continue }
            while cursor < text.length && line < point.line {
                cursor = NSMaxRange(text.lineRange(for: NSRange(location: cursor, length: 0)))
                line += 1
            }
            guard cursor < text.length, line == point.line else { continue }
            let name = choices.count == 1 ? point.name : "Choose a declaration on line \(line)"
            let identifier = point.preview ? "launch-preview-\(line)" : "launch-editor-\(line)"
            #if os(macOS)
            let button = NSButton()
            button.isBordered = false
            button.title = ""
            button.image = NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: name)
            button.contentTintColor = .controlAccentColor
            button.target = self
            button.action = #selector(press(_:))
            button.toolTip = name
            button.setAccessibilityLabel(name)
            button.setAccessibilityIdentifier(identifier)
            #else
            let button = UIButton(type: .system)
            button.setImage(UIImage(systemName: "play.circle.fill"), for: .normal)
            if choices.count == 1 {
                button.addTarget(self, action: #selector(press(_:)), for: .touchUpInside)
            } else {
                button.menu = UIMenu(children: choices.map { choice in
                    UIAction(title: choice.name) { _ in Task { @MainActor in choice.run() } }
                })
                button.showsMenuAsPrimaryAction = true
            }
            button.accessibilityLabel = name
            button.accessibilityIdentifier = identifier
            #endif
            button.tag = number
            view.addSubview(button)
            buttons.append(button)
            indices.append(cursor)
        }
        #if os(macOS)
        // NSTextView is normally an accessibility leaf. Expose its embedded
        // buttons while keeping the text area itself editable.
        view.setAccessibilityChildren(buttons.isEmpty ? nil : buttons)
        #endif
        layoutButtons()
    }

    private var placing = false
    @objc private func layoutButtons() {
        guard !placing, let view else { return }
        placing = true
        defer { placing = false }
        for (button, offset) in zip(buttons, indices) {
            #if os(macOS)
            guard offset < (view.string as NSString).length, let layout = view.layoutManager else { continue }
            let glyph = layout.glyphIndexForCharacter(at: offset)
            guard glyph < layout.numberOfGlyphs else { continue }
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let height = min(18, line.height)
            button.frame = NSRect(x: 4, y: (view.textContainerOrigin.y + line.midY - height / 2).rounded(),
                                  width: 23, height: height)
            #else
            guard let position = view.position(from: view.beginningOfDocument, offset: offset) else { continue }
            let caret = view.caretRect(for: position)
            let height = min(28, caret.height)
            button.frame = CGRect(x: 0, y: (caret.midY - height / 2).rounded(), width: 38, height: height)
            #endif
        }
    }
}
