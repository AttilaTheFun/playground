#if os(WASI) || (canImport(WasmKit) && canImport(IsomerSwiftUI) && canImport(ShakerWorkspace))
import Foundation
import IsomerSwiftUI
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif

/// Only data for ordinary native controls crosses the interpreter boundary.
/// No guest layout, URL, host view or presentation is installed.
enum GuestEditorControl: Sendable, Equatable {
    case label(String)
    case button(id: String, title: String)
    case slider(id: String, fraction: Double)
    case textField(id: String, title: String, value: String)
    case toggle(id: String, title: String, isOn: Bool)
    case swatches([[Swatch]])

    struct Swatch: Sendable, Equatable, Identifiable {
        let id, label: String
        let red, green, blue: Double

        var action: GuestEditorControl { .button(id: id, title: label) }
    }

    /// Consecutive button rows share a wrapping action area. A label, field
    /// or slider introduces a new section and keeps its authored position.
    static func layout(_ controls: [Self]) -> [Range<Int>] {
        var rows = [Range<Int>]()
        var position = controls.startIndex
        while position < controls.endIndex {
            let start = position
            position += 1
            if case .button = controls[start] {
                while position < controls.endIndex, case .button = controls[position] {
                    position += 1
                }
            }
            rows.append(start..<position)
        }
        return rows
    }

    /// A swatch sends the same event as a text button. Never accept an ID
    /// or label not present in the panel returned for this session.
    func allows(_ event: Self) -> Bool {
        switch self {
        case .swatches(let rows): rows.contains { $0.contains { $0.action == event } }
        case .button, .slider, .textField, .toggle: self == event
        case .label: false
        }
    }

    /// Forward only the single input appropriate to the authorized control.
    /// The guest receives completed text, never focus, selection or key events.
    func event(fraction: Double?, text: String?) throws -> (id: String, value: String) {
        switch self {
        case .button(let id, _) where fraction == nil && text == nil:
            return (id, "")
        case .slider(let id, _) where text == nil:
            guard let fraction, (0...1).contains(fraction) else { throw GuestEditorFault.badReply }
            return (id, String(fraction))
        case .textField(let id, _, let initial) where fraction == nil:
            guard let text, WasmEditorSession.acceptsSingleLine(text),
                  !text.utf8.elementsEqual(initial.utf8) else { throw GuestEditorFault.badReply }
            return (id, text)
        case .toggle(let id, _, let isOn) where fraction == nil && text == nil:
            return (id, isOn ? "0" : "1")
        default: throw GuestEditorFault.badTree
        }
    }

    private static func validTitle(_ title: String) -> Bool {
        (1...128).contains(title.utf8.count)
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && WasmEditorSession.acceptsSingleLine(title)
    }

    /// Only a standard labeled switch has this exact shape. Never interpret
    /// a stand-alone host view, options, parameters or guest layout.
    private static func toggleRow(_ node: IsoFlat_Node) -> Self? {
        guard node.kind == .stack, node.axis == .horizontal, node.ch.count == 3 else { return nil }
        let label = node.ch[0], gap = node.ch[1], toggle = node.ch[2]
        guard label.kind == .text, let title = label.v, validTitle(title), gap.kind == .spacer,
              [label, gap].allSatisfy({ plain($0) && $0.tap == nil && $0.ch.isEmpty }),
              toggle.kind == .hostview, toggle.view == "toggle", toggle.ch.isEmpty,
              toggle.src == nil, toggle.tap == nil, toggle.drag == nil, toggle.dismiss == nil,
              toggle.params.isEmpty, toggle.options.isEmpty, let id = toggle.edit,
              let value = toggle.v, value == "0" || value == "1" else { return nil }
        return .toggle(id: id, title: title, isOn: value == "1")
    }

    /// Recognize only a rectangular grid of labeled, single-color buttons.
    /// Layout, sizes and all other drawing attributes stay guest-side.
    private static func grid(_ node: IsoFlat_Node) -> [[Swatch]]? {
        guard node.kind == .stack, node.axis == .vertical, (1...8).contains(node.ch.count),
              let width = node.ch.first?.ch.count, (1...6).contains(width) else { return nil }
        var rows = [[Swatch]]()
        for row in node.ch {
            guard row.kind == .stack, row.axis == .horizontal, row.ch.count == width,
                  plain(row), row.tap == nil else { return nil }
            var cells = [Swatch]()
            for cell in row.ch {
                let labels = cell.params.filter { $0.key == "a11yLabel" }
                guard cell.kind == .box, plain(cell), let id = cell.tap,
                      labels.count == 1, let label = labels[0].value, (1...128).contains(label.utf8.count),
                      !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      label.rangeOfCharacter(from: .controlCharacters) == nil,
                      cell.ch.count == 1, var tile = cell.ch.first else { return nil }
                while tile.kind == .box {
                    guard plain(tile), tile.tap == nil, tile.ch.count == 1 else { return nil }
                    tile = tile.ch[0]
                }
                guard tile.kind == .shape, tile.shape == .rect, tile.ch.isEmpty, plain(tile),
                      tile.tap == nil, tile.stroke == nil, let color = tile.fill, color.a == 1,
                      [color.r, color.g, color.b].allSatisfy({ (0...1).contains($0) }) else { return nil }
                cells.append(Swatch(id: id, label: label, red: Double(color.r),
                                    green: Double(color.g), blue: Double(color.b)))
            }
            rows.append(cells)
        }
        return rows
    }

    private static func plain(_ node: IsoFlat_Node) -> Bool {
        node.src == nil && node.view == nil && node.drag == nil && node.dismiss == nil && node.edit == nil
            && node.gradient == nil && (node.key?.utf8.count ?? 0) <= 256
    }

    static func panel(_ frame: [UInt8]) throws -> [Self] {
        try checkDepth(frame)
        let patch = try IsoFlat_Patch(patchBytes: frame)
        guard patch.ops.count == 1, let op = patch.ops.first, op.path == "n", !op.attrsOnly, !op.hasOrder,
              op.inserts.isEmpty, let root = op.node else { throw GuestEditorFault.badTree }
        var controls = [Self]()
        var identifiers = Set<String>()
        func reserve(_ id: String) throws {
            guard (1...256).contains(id.utf8.count), identifiers.insert(id).inserted,
                  identifiers.count <= 32 else { throw GuestEditorFault.badTree }
        }
        func collect(_ node: IsoFlat_Node, inButton: Bool = false) throws -> [String] {
            guard node.src == nil, node.view == nil, node.drag == nil, node.dismiss == nil,
                  node.key == nil || (node.key?.utf8.count ?? 0) <= 256,
                  node.edit == nil || node.kind == .slider || node.kind == .textfield else { throw GuestEditorFault.badTree }
            let button = node.tap != nil
            guard !inButton || !button else { throw GuestEditorFault.badTree }
            if !inButton, !button, let toggle = toggleRow(node), case .toggle(let id, _, _) = toggle {
                try reserve(id)
                controls.append(toggle)
                return []
            }
            if !inButton, !button, let rows = grid(node) {
                for row in rows {
                    for swatch in row { try reserve(swatch.id) }
                }
                controls.append(.swatches(rows))
                return []
            }
            var titles = [String]()
            switch node.kind {
            case .text:
                guard let text = node.v, text.utf8.count <= 2048, node.ch.isEmpty else { throw GuestEditorFault.badTree }
                if inButton || button { titles.append(text) } else { controls.append(.label(text)) }
            case .slider:
                guard !inButton, !button, node.ch.isEmpty, let id = node.edit,
                      let fraction = node.num, (0...1).contains(fraction) else { throw GuestEditorFault.badTree }
                try reserve(id)
                controls.append(.slider(id: id, fraction: fraction))
            case .textfield:
                let labels = node.params.filter { $0.key == "a11yLabel" }
                let styles = ["textStyle", "a11yLabel", "fieldStyle", "mono", "colorName", "autoColor", "autoFont"]
                guard !inButton, !button, node.ch.isEmpty, node.options.isEmpty, let id = node.edit,
                      node.params.allSatisfy({ styles.contains($0.key ?? "") }), labels.count <= 1,
                      let title = labels.first?.value ?? node.placeholder, validTitle(title),
                      let value = node.v, WasmEditorSession.acceptsSingleLine(value)
                else { throw GuestEditorFault.badTree }
                try reserve(id)
                controls.append(.textField(id: id, title: title, value: value))
            case .box, .stack, .scroll, .divider, .spacer:
                for child in node.ch { titles += try collect(child, inButton: inButton || button) }
            default: throw GuestEditorFault.badTree
            }
            if let tap = node.tap {
                try reserve(tap)
                let title = titles.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                guard (1...256).contains(title.utf8.count) else { throw GuestEditorFault.badTree }
                controls.append(.button(id: tap, title: title))
                return []
            }
            return titles
        }
        _ = try collect(root)
        guard !identifiers.isEmpty, controls.count <= 64 else { throw GuestEditorFault.badTree }
        return controls
    }

    /// Isomer's tree reader recursively decodes child nodes. Bound the message
    /// shape *before* giving it guest bytes. Field numbers follow tree.proto.
    private static func checkDepth(_ frame: [UInt8]) throws {
        guard frame.count <= 65_536 else { throw GuestEditorFault.oversized }
        var budget = 128
        func visit(_ bytes: ArraySlice<UInt8>, depth: Int) throws {
            guard depth < 24, budget > 0 else { throw GuestEditorFault.oversized }
            budget -= 1
            var index = bytes.startIndex
            func varint() throws -> UInt64 {
                var value: UInt64 = 0
                for shift in stride(from: 0, through: 63, by: 7) {
                    guard index < bytes.endIndex else { throw GuestEditorFault.badTree }
                    let byte = bytes[index]
                    index += 1
                    value |= UInt64(byte & 127) << shift
                    if byte < 128 { return value }
                }
                throw GuestEditorFault.badTree
            }
            while index < bytes.endIndex {
                let tag = try varint()
                guard tag > 0, tag <= UInt32.max else { throw GuestEditorFault.badTree }
                switch tag & 7 {
                case 0: _ = try varint()
                case 1: index += 8
                case 5: index += 4
                case 2:
                    let size = try varint()
                    guard size <= bytes.endIndex - index else { throw GuestEditorFault.badTree }
                    let end = index + Int(size)
                    let field = tag >> 3
                    if depth == 0 ? field == 1 : depth == 1 ? field == 2 || field == 5 : field == 45 {
                        try visit(bytes[index..<end], depth: depth + 1)
                    }
                    index = end
                default: throw GuestEditorFault.badTree
                }
            }
            guard index == bytes.endIndex else { throw GuestEditorFault.badTree }
        }
        try visit(frame[...], depth: 0)
    }
}
#endif
