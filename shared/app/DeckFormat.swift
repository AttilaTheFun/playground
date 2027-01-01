#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

extension DeckEditor {
    func elementControls(_ item: SlideElement, index: Int) -> some View {
        let original = deck
        let selected = focus
        func update(_ edit: @escaping (inout SlideElement) -> Void) {
            format(edit, in: original, at: selected)
        }
        return Group {
            heading(item.label)
            if item.kind != .line && item.kind != .image {
                HStack {
                    Button(item.text.isEmpty ? "Add Text" : "Edit Text") {
                        draft = Draft(deck: original, at: selected, text: item.text)
                    }
                    .accessibilityIdentifier("deck-edit-text")
                    if !item.text.isEmpty {
                        Button("Style Words") {
                            words = WordDraft(deck: original, at: selected, value: item)
                        }
                        .accessibilityIdentifier("deck-style-words")
                    }
                }
                .disabled(applying)
                if !item.text.isEmpty && OfficeTextLayout(item).clipped {
                    Text("Some text is outside this box. Enlarge the box or reduce the type size.")
                        .font(.callout).foregroundColor(.orange)
                        .accessibilityIdentifier("deck-text-overflow")
                    Button("Fit Text") {
                        if let smaller = item.fittingText() {
                            commit(.replace(smaller), original: original, at: selected)
                        } else {
                            issue = "The text needs a larger box or smaller margins."
                        }
                    }
                    .accessibilityIdentifier("deck-fit-text")
                }
                if !item.text.isEmpty || item.kind == .text {
                    typeControls(item.textStyle()) { change in
                        update { $0.styleText(change) }
                    }
                    HStack(spacing: 6) {
                        ForEach(SlideElement.Alignment.allCases, id: \.rawValue) { alignment in
                            choice(alignment.rawValue.capitalized, item.alignment == alignment) {
                                update { $0.alignment = alignment }
                            }
                        }
                    }
                    HStack(spacing: 6) {
                        ForEach(SlideElement.VerticalAlignment.allCases, id: \.rawValue) { anchor in
                            choice(anchor == .center ? "Middle" : anchor.rawValue.capitalized,
                                   item.verticalAlignment == anchor) {
                                update { $0.verticalAlignment = anchor }
                            }
                        }
                    }
                    SlideMargins(item: item) { margins in
                        update { $0.textInsets = margins }
                    }
                }
                Divider()
                DeckColors(label: "Fill", value: item.fill, optional: true) { value in
                    update {
                        $0.fill = value
                        if value == nil { $0.fillOpacity = 1 }
                    }
                }
                if item.fill != nil {
                    DeckNumber(title: "Opacity %", value: item.fillOpacity * 100, step: 5, range: 0...100) { percent in
                        update { $0.fillOpacity = percent / 100 }
                    }
                }
            }
            if item.kind != .image {
                DeckColors(label: "Stroke", value: item.kind == .line ? item.stroke ?? item.color : item.stroke,
                           optional: item.kind != .line) { value in
                    update { $0.stroke = value }
                }
                if item.kind == .line || item.stroke != nil {
                    DeckNumber(title: "Weight", value: item.strokeWidth, step: 1, range: 0...1584) { width in
                        update { $0.strokeWidth = width }
                    }
                }
                Divider()
            }
            HStack(spacing: 5) {
                Button("Duplicate") { commit(.duplicate) }.accessibilityIdentifier("deck-copy-object")
                Button("Delete") { commit(.delete) }.accessibilityIdentifier("deck-delete-object")
            }
            HStack(spacing: 5) {
                Button("Backward") { commit(.move(to: index - 1)) }
                    .disabled(index == 0).accessibilityIdentifier("deck-lower")
                Button("Forward") { commit(.move(to: index + 1)) }
                    .disabled(index == slide.elements.count - 1).accessibilityIdentifier("deck-raise")
            }
            Button("All Objects") { show(.layers) }
                .disabled(applying)
                .accessibilityIdentifier("deck-all-objects")
            Divider()
            Text("Size & Position").font(.headline)
            DeckNumber(title: "X", value: item.x, step: 5, range: -65_536...65_536) { x in update { $0.x = x } }
            DeckNumber(title: "Y", value: item.y, step: 5, range: -65_536...65_536) { y in update { $0.y = y } }
            DeckNumber(title: "Width", value: item.width, step: 5, range: (item.kind == .line ? 0 : 1)...65_536) {
                width in update { $0.width = width }
            }
            DeckNumber(title: "Height", value: item.height, step: 5, range: (item.kind == .line ? 0 : 1)...65_536) {
                height in update { $0.height = height }
            }
            DeckNumber(title: "Angle", value: item.rotation, step: 5, range: -3600...3600) { angle in
                update { $0.rotation = angle }
            }
        }
    }

    func choice(_ title: String, _ active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.subheadline.bold())
                .foregroundColor(active ? .white : .primary)
                .padding(.horizontal, 8)
                .frame(minHeight: 30)
                .background(active ? Color.accentColor : Color.secondary.opacity(0.13))
                .cornerRadius(7)
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(active ? "Selected" : ""))
        .accessibilityIdentifier("deck-style-\(title.lowercased())")
    }
}

struct DeckColors: View {
    static let colors: [UInt32] = [
        0xFFFFFF, 0xF8F6EF, 0xFFAE73, 0xD84F4D, 0x945BC5, 0x19815D,
        0x000000, 0x112348, 0x3757BB, 0xA8CEFF, 0xF5D052, 0x687089,
    ]

    let label: String
    let value: UInt32?
    var optional = false
    let change: (UInt32?) -> Void
    @State private var custom: String?

    private func hex(_ color: UInt32) -> String {
        let digits = String(color, radix: 16, uppercase: true)
        return "#" + String(repeating: "0", count: 6 - digits.count) + digits
    }

    private var typed: UInt32? {
        guard var input = custom else { return nil }
        if input.hasPrefix("#") { input.removeFirst() }
        guard input.utf8.count == 6, input.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(input, radix: 16)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(verbatim: label).font(.subheadline.bold())
                Spacer(minLength: 4)
                Button(value.map(hex) ?? "Custom") { custom = hex(value ?? 0) }
                    .accessibilityIdentifier("deck-custom-\(label)")
                if optional {
                    Button("None") { custom = nil; change(nil) }.disabled(value == nil)
                }
            }
            if custom != nil {
                HStack {
                    TextField("#RRGGBB", text: Binding(get: { custom ?? "" }, set: { custom = $0 }))
                        .onSubmit(apply)
                    Button("Set", action: apply).disabled(typed == nil)
                    Button("Cancel") { custom = nil }
                }
            }
            swatches(0..<6)
            swatches(6..<12)
        }
        .onChange(of: value) { _, _ in custom = nil }
    }

    private func swatches(_ range: Range<Int>) -> some View {
        HStack(spacing: 6) {
            ForEach(range, id: \.self) { index in
                let color = Self.colors[index]
                Button { custom = nil; change(color) } label: {
                    Circle().fill(Color.slide(color))
                        .overlay { Circle().stroke(Color.secondary.opacity(0.3)) }
                        .padding(3)
                        .overlay { Circle().stroke(color == value ? Color.accentColor : Color.clear, lineWidth: 2) }
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label) \(hex(color))")
                .accessibilityValue(Text(value == color ? "Selected" : ""))
                .accessibilityIdentifier("deck-color-\(label)-\(index)")
            }
        }
    }

    private func apply() {
        if let typed { change(typed); custom = nil }
    }
}

struct DeckNumber: View {
    let title: String
    let value: Double
    let step: Double
    let range: ClosedRange<Double>
    let change: (Double) -> Void
    @State private var input: String?

    private var number: String {
        let v = (value * 100).rounded() / 100
        return v == v.rounded() ? String(Int(v)) : String(v)
    }

    var body: some View {
        HStack(spacing: 5) {
            Text(verbatim: title).font(.subheadline).lineLimit(1)
            Spacer(minLength: 3)
            TextField(title, text: Binding(get: { input ?? number }, set: { input = $0 }))
                .frame(width: 70)
                .onSubmit(apply)
                .accessibilityLabel(title)
            if input == nil {
                Button("−") { change(max(range.lowerBound, value - step)) }
                    .disabled(value <= range.lowerBound)
                    .accessibilityLabel("Decrease \(title)")
                Button("+") { change(min(range.upperBound, value + step)) }
                    .disabled(value >= range.upperBound)
                    .accessibilityLabel("Increase \(title)")
            } else {
                Button("Set", action: apply).disabled(parsed == nil)
                Button("×") { input = nil }.accessibilityLabel("Cancel")
            }
        }
        .onChange(of: value) { _, _ in input = nil }
    }

    private var parsed: Double? {
        guard let input, let new = Double(input), range.contains(new) else { return nil }
        return new
    }

    private func apply() {
        if let parsed { input = nil; change(parsed) }
    }
}
#endif
