#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerMedia
import SwiftUI

extension DocumentEditor {
    var pageTools: some View {
        let value = model
        func update(_ edit: (inout Article) -> Void) {
            var next = value
            edit(&next)
            stageChange(next, original: value)
        }
        func size(_ width: Double, _ height: Double) {
            update { $0.width = width; $0.height = height }
        }
        return Group {
            Text("Page setup").font(.headline)
            Text("\(Int(value.width)) × \(Int(value.height)) pt")
                .font(.subheadline).foregroundColor(.secondary)
            HStack {
                Button("Letter") { size(612, 792) }
                    .accessibilityIdentifier("document-letter")
                Button("A4") { size(595.3, 841.9) }
                    .accessibilityIdentifier("document-a4")
                Button("Rotate") { size(value.height, value.width) }
                    .accessibilityIdentifier("document-rotate")
            }
            Text("Margins").font(.subheadline.bold())
            HStack(spacing: 5) {
                ForEach([36, 54, 72], id: \.self) { margin in
                    choice("\(margin) pt", selected: value.margin == Double(margin), id: "margin-\(margin)") {
                        update { $0.margin = Double(margin) }
                    }
                }
            }
            Divider()
            Text("Header").font(.subheadline.bold())
            TextField("Top of every page", text: Binding(get: { value.header }, set: { label in
                update { $0.header = label }
            }))
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("document-header")
            Text("Footer").font(.subheadline.bold())
            TextField("Bottom of every page", text: Binding(get: { value.footer }, set: { label in
                update { $0.footer = label }
            }))
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("document-footer")
            Toggle("Page numbers", isOn: Binding(get: { value.pageNumbers }, set: { enabled in
                update { $0.pageNumbers = enabled }
            }))
            .accessibilityIdentifier("document-page-numbers")
            Text("Keep each label to one line. Page numbers appear at the lower right.")
                .font(.caption).foregroundColor(.secondary)
        }
    }
}
#endif
