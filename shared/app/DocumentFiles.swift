#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerMedia
import SwiftUI

extension DocumentEditor {
    var fileTools: some View {
        let original = model
        let at = point
        return Group {
            Text("Import").font(.headline)
            OfficeImportButton(label: "Import Word…", format: .docx) { data in
                openWord(data, original: original, at: at)
            }
            .accessibilityIdentifier("document-import-word")
            Text("Review the pages before inserting them here or replacing this document.")
                .font(.caption).foregroundColor(.secondary)
            Divider()
            Text("Export").font(.headline)
            OfficeExportButton(label: "Export Word", filename: "Document.docx") { try original.docx() }
                .accessibilityIdentifier("document-export-word")
            Text("Editable text, links, pictures and tables.")
                .font(.caption).foregroundColor(.secondary)
            OfficeExportButton(label: "Export PDF", filename: "Document.pdf", owner: "document") { try original.pdf() }
                .accessibilityIdentifier("document-export-pdf")
            Text("Keeps the page breaks shown in the preview.")
                .font(.caption).foregroundColor(.secondary)
            notices(original.warnings + ((try? pageCache.pdfWarnings(for: original)) ?? []))
        }
    }

    private func notices(_ warnings: [String]) -> some View {
        ForEach(warnings.indices, id: \.self) { index in
            Text(verbatim: warnings[index]).font(.callout).foregroundColor(.orange)
        }
    }

    private func openWord(_ data: Data, original: Article, at: DocumentPosition) {
        cancelOpening()
        issue = nil
        pending = Task { @MainActor in
            defer { if !Task.isCancelled { pending = nil } }
            do {
                let value = try await officeFileWork {
                    let next = try Article.importingWord(data).document
                    if !next.hasNewPictures { _ = try next.swiftSource() }
                    _ = try next.layout()
                    return next
                }
                guard !Task.isCancelled else { return }
                review = Review(original: original, at: at, incoming: value)
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }

    func cancelOpening() {
        pending?.cancel()
        pending = nil
    }

    func reviewTools(_ current: Review) -> some View {
        let incoming = current.incoming
        let original = current.original
        return Group {
            Text("\(incoming.blocks.count) blocks · \(Int(incoming.width)) × \(Int(incoming.height)) pt")
                .font(.subheadline.bold()).accessibilityIdentifier("document-review")
            if original != source {
                Text("The document changed while opening this file. Cancel and open it again.")
                    .font(.callout).foregroundColor(.orange)
            } else {
                notices(incoming.warnings)
                Text("Insert keeps your page setup and labels. Replace uses the incoming document’s settings.")
                    .font(.callout).foregroundColor(.secondary)
                Button("Insert After Block \(current.at.block + 1)") {
                    if insert(incoming.blocks, in: original, after: current.at, warnings: incoming.warnings) {
                        review = nil
                    }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("document-import-insert")
                Button("Replace Document") {
                    if commit(incoming, from: original, at: .init()) { review = nil }
                }
                .accessibilityIdentifier("document-import-replace")
            }
        }
    }
}
#endif
