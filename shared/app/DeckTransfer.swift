#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

extension DeckEditor {
    var fileControls: some View {
        let model = deck
        let at = focus
        return Group {
            heading("Import & Export")
            OfficeImportButton(label: "Import PowerPoint…", format: .pptx) { data in
                open(data, original: model, at: at)
            }
            Text("Review a .pptx before adding its slides to your deck. The original file stays unchanged.")
                .font(.caption).foregroundColor(.secondary)
            Divider()
            OfficeExportButton(label: "Export PowerPoint", filename: "Presentation.pptx") { try model.pptx() }
            Text("Includes editable objects and speaker notes.").font(.caption).foregroundColor(.secondary)
            OfficeExportButton(label: "Export PDF", filename: "Presentation.pdf") { try model.pdf() }
            Text("One page per slide. Speaker notes stay private.").font(.caption).foregroundColor(.secondary)
            ForEach(Array(Set(model.warnings + model.pdfWarnings)).sorted(), id: \.self) { warning in
                Text(verbatim: warning).font(.caption).foregroundColor(.orange)
            }
        }
    }

    private func open(_ data: Data, original: Deck, at: Deck.Selection) {
        cancelOpening()
        issue = nil
        pending = Task { @MainActor in
            defer { if !Task.isCancelled { pending = nil } }
            do {
                let result = try await officeFileWork {
                    let read = try Deck.importingPowerPoint(data)
                    if !read.deck.hasNewPictures { _ = try read.deck.swiftSource() }
                    return read
                }
                guard !Task.isCancelled else { return }
                review = Review(original: original, at: at, incoming: result.deck, warnings: result.warnings)
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }

    func cancelOpening() {
        pending?.cancel()
        pending = nil
    }

    func reviewControls(_ candidate: Review) -> some View {
        let new = candidate.incoming
        let old = candidate.original
        return Group {
            heading("Review PowerPoint", close: false)
            Text("\(new.slides.count) slides · \(Int(new.width)) × \(Int(new.height)) pt")
                .font(.subheadline).accessibilityIdentifier("deck-review")
            Text("Previewing slide \(candidate.index + 1) of \(new.slides.count) from the file.")
                .font(.caption).foregroundColor(.secondary)
            if old != deck {
                Text("The presentation changed. Cancel and open the file again.")
                    .font(.callout).foregroundColor(.orange)
            } else {
                ForEach(candidate.warnings, id: \.self) { warning in
                    Text(verbatim: warning).font(.callout).foregroundColor(.orange)
                }
                if old.width != new.width || old.height != new.height {
                    Text("Insert fits the slides to this deck. Replace keeps the incoming slide size.")
                        .font(.caption).foregroundColor(.secondary)
                }
                Button("Insert After Slide \(candidate.at.slide + 1)") {
                    accept(.insertSlides(new), candidate)
                }
                .buttonStyle(.borderedProminent)
                .disabled(old.slides.count + new.slides.count > Deck.slideLimit)
                .accessibilityIdentifier("deck-import-insert")
                Button("Replace All Slides") { accept(.replaceSlides(new), candidate) }
                    .accessibilityIdentifier("deck-import-replace")
            }
            Button("Cancel") { review = nil; issue = nil }
                .accessibilityIdentifier("deck-import-cancel")
        }
    }

    private func accept(_ operation: Deck.Edit, _ candidate: Review) {
        if commit(operation, original: candidate.original, at: candidate.at) { review = nil }
    }
}
#endif
