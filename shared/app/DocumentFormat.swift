#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerMedia
import SwiftUI

extension DocumentEditor {
    typealias ParagraphChange = ((inout Article.Paragraph) -> Void) -> Void

    func choice(_ label: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: label)
                .font(.subheadline)
                .foregroundColor(selected ? Color.accentColor : Color.primary)
                .lineLimit(1)
        }
        .background(selected ? Color.accentColor.opacity(0.13) : Color.clear)
        .cornerRadius(6)
        .accessibilityIdentifier("document-\(id)")
    }

    func styleChoices(_ paragraph: Article.Paragraph, update: @escaping ParagraphChange) -> some View {
        func style(_ kind: Article.Paragraph.Kind, _ title: String) -> some View {
            choice(title, selected: paragraph.kind == kind, id: "style-\(kind.rawValue)") {
                update { $0.kind = kind }
            }
        }
        return Group {
            HStack(spacing: 5) {
                style(.body, "Body")
                style(.title, "Title")
                style(.heading, "Heading")
            }
            HStack(spacing: 5) {
                style(.subheading, "Subtitle")
                style(.bullet, "Bullet")
                style(.number, "Number")
            }
            HStack(spacing: 5) {
                ForEach(SlideElement.Alignment.allCases, id: \.rawValue) { alignment in
                    choice(alignment.rawValue.capitalized, selected: paragraph.alignment == alignment,
                           id: "align-\(alignment.rawValue)") { update { $0.alignment = alignment } }
                }
            }
        }
    }

    func formatTools(_ paragraph: Article.Paragraph, run: Range<Int>?, update: @escaping ParagraphChange) -> some View {
        let value = run.map { paragraph.runs[$0.lowerBound] } ?? paragraph.runs.first ?? TextRun("")
        let inherited = paragraph.kind == .title || paragraph.kind == .heading || paragraph.kind == .subheading
        let size = value.size ?? (paragraph.kind == .title ? 32 : paragraph.kind == .heading ? 20 : inherited ? 15 : 12)
        func apply(_ change: (inout TextRun) -> Void) { update { $0.format(run, apply: change) } }
        func toggle(_ key: WritableKeyPath<TextRun, Bool?>, _ label: String, _ fallback: Bool = false) -> some View {
            let state = value[keyPath: key] ?? fallback
            return choice(label, selected: state, id: label.lowercased()) { apply { $0[keyPath: key] = !state } }
        }
        func family(_ label: String, _ font: String?) -> some View {
            choice(label, selected: value.font == font, id: "font-\(label.lowercased())") {
                apply { $0.font = font }
            }
        }
        return Group {
            Divider()
            Text(run == nil ? "All text" : "Selected text").font(.subheadline.bold())
            HStack(spacing: 5) {
                toggle(\.bold, "Bold", inherited)
                toggle(\.italic, "Italic")
            }
            HStack(spacing: 5) {
                toggle(\.underline, "Underline", value.link != nil)
                toggle(\.strike, "Strike")
            }
            HStack(spacing: 5) {
                family("Auto", nil)
                family("Arial", "Arial")
                family("Times", "Times New Roman")
                family("Mono", "Courier New")
            }
            HStack {
                Text(verbatim: (size == size.rounded() ? String(Int(size)) : String(size)) + " pt").font(.subheadline)
                Spacer()
                Button("−") { apply { $0.size = max(1, size - 1) } }.accessibilityLabel("Smaller type")
                Button("+") { apply { $0.size = min(4000, size + 1) } }.accessibilityLabel("Larger type")
                Button("Auto") { apply { $0.size = nil } }
            }
            swatches("Ink", id: "ink", current: value.color,
                     colors: [0x1D2535, 0x1768A6, 0x08756D, 0xAB3B23, 0x7542A6, 0xFFFFFF]) { rgb in
                apply { $0.color = rgb }
            }
            swatches("Highlight", id: "highlight", current: value.highlight,
                     colors: [0xFFE9AA, 0xD3EAFF, 0xC3EDD1, 0xFFD0D5, 0xEBD4FF, 0xE2E7EB]) { rgb in
                apply { $0.highlight = rgb }
            }
            linkTools(paragraph, run: run, value: value)
            Button("Clear Formatting") {
                apply { $0 = TextRun($0.text, link: $0.link) }
            }
            .accessibilityIdentifier("document-clear-format")
        }
    }

    @ViewBuilder private func linkTools(_ paragraph: Article.Paragraph, run: Range<Int>?, value: TextRun) -> some View {
        let original = model
        let position = point
        Text("Bookmark this paragraph").font(.subheadline.bold())
        TextField("Name, such as Summary", text: Binding(get: { paragraph.bookmark ?? "" }, set: { text in
            var next = paragraph
            next.bookmark = text.isEmpty ? nil : text
            stageChange(position.replacing(next, in: original), original: original)
        }))
        .textFieldStyle(.roundedBorder)
        .accessibilityIdentifier("document-bookmark")
        if paragraph.runs.count <= 1 || run != nil {
            Text("Link").font(.subheadline.bold())
            TextField("https://, mailto: or #bookmark:Name", text: Binding(get: { value.link ?? "" }, set: { text in
                var next = paragraph
                next.format(run) { $0.link = text.isEmpty ? nil : text }
                stageChange(position.replacing(next, in: original), original: original)
            }))
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("document-link")
            Text("Use #bookmark:Summary to link to that paragraph. Links travel with Word files.").font(.caption).foregroundColor(.secondary)
        } else {
            Text("Select one run to edit its link.").font(.caption).foregroundColor(.secondary)
        }
    }

    private func swatches(_ label: String, id: String, current: UInt32?, colors: [UInt32],
                          set: @escaping (UInt32?) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: label).font(.caption.bold())
            HStack(spacing: 7) {
                ForEach(colors, id: \.self) { color in
                    Button { set(color) } label: {
                        Circle().fill(Color.slide(color))
                            .frame(width: 24, height: 24)
                            .overlay { Circle().stroke(current == color ? Color.accentColor : Color.secondary.opacity(0.35),
                                                       lineWidth: current == color ? 3 : 1) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(label) \(String(color, radix: 16))")
                    .accessibilityIdentifier("document-\(id)-\(String(color, radix: 16))")
                }
                Button("Auto") { set(nil) }
            }
        }
    }
}
#endif
