#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerMedia
import SwiftUI

extension DocumentEditor {
    func writeOnPage(_ at: DocumentPosition) {
        guard !busy, source.blocks.indices.contains(at.block),
              case .paragraph(let paragraph) = source.blocks[at.block] else { return }
        let target = DocumentPosition(block: at.block)
        do {
            frozenPages = try pageCache.pages(for: source)
        } catch {
            issue = error.localizedDescription
            return
        }
        if let index = manualPage, !frozenPages.indices.contains(index) || !frozenPages[index].blockIndices.contains(target.block) {
            manualPage = nil
        }
        expanded = true
        selection = target
        draft = Draft(original: source, at: target, working: source)
        // Existing manual breaks (for example an address) stay within the
        // paragraph. Newly written paragraphs flow when the user applies.
        flow = !paragraph.text.contains(where: \.isNewline)
        onPaper = true
        paperFocus = UUID()
        issue = nil
        panel = .write
    }

    func leavePaper() {
        onPaper = false
        paperFocus = nil
        frozenPages = []
        expanded = false
    }

    struct PaperInput {
        let text: Binding<String>
        let request: UUID?
        let takeFocus: @MainActor (UUID) -> Bool
    }

    var paperInput: PaperInput? {
        guard onPaper, let draft, draft.at.paragraph(in: draft.working) != nil else { return nil }
        let target = draft.at
        let text = Binding<String>(get: {
            guard let active = self.draft else { return "" }
            return active.at.paragraph(in: active.working)?.text ?? ""
        }, set: { value in
            guard let active = self.draft, var paragraph = active.at.paragraph(in: active.working) else { return }
            paragraph.replaceText(value, in: nil)
            self.draft?.working = active.at.replacing(paragraph, in: active.working)
            issue = nil
        })
        return PaperInput(text: text, request: paperFocus) { token in
            guard paperFocus == token, onPaper, self.draft?.at == target, point == target else { return false }
            paperFocus = nil
            return true
        }
    }

    func applyDraft(_ draft: Draft) {
        var value = draft.working
        if flow, let paragraph = draft.at.paragraph(in: value) {
            do {
                let parts = try paragraph.flowing(limit: Article.blockLimit - value.blocks.count + 1)
                value.blocks.replaceSubrange(draft.at.block...draft.at.block, with: parts.map(Article.Block.paragraph))
            } catch {
                issue = error.localizedDescription
                return
            }
        }
        if commit(value, from: draft.original, at: point) {
            self.draft = nil
            flow = false
            leavePaper()
        }
    }
}

extension ShakerMedia.Document.Paragraph {
    /// Split a new passage at Returns, retaining inline style and links.
    /// Continue lists, but follow a heading with ordinary body text.
    func flowing(limit: Int) throws -> [Self] {
        var result = [Self]()
        var next = Self([], kind: kind, alignment: alignment, bookmark: bookmark)
        var budget = ShakerMedia.Document.runLimit
        for run in runs {
            let lines = run.text.split(maxSplits: limit, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            for (i, line) in lines.enumerated() {
                if i > 0 {
                    result.append(next)
                    guard result.count < limit else { throw DocumentFailure.limit }
                    let continuing = kind == .number || kind == .bullet
                    next = Self([], kind: continuing ? kind : .body, alignment: alignment)
                }
                guard !line.isEmpty || run.text.isEmpty else { continue }
                budget -= 1
                guard budget >= 0 else { throw DocumentFailure.limit }
                var section = run
                section.text = String(line)
                next.runs.append(section)
            }
        }
        result.append(next)
        return result
    }
}

/// A local native text control receives focus only after a deliberate edit.
/// The original paper stays still beneath it while the paragraph grows.
struct DocumentInlineField: View {
    let input: DocumentEditor.PaperInput
    let box: CGRect
    let sheet: CGSize
    let fontSize: CGFloat
    @FocusState private var focused: Bool

    var body: some View {
        let width = min(sheet.width, max(128, box.width + 12))
        let height = min(sheet.height, max(84, min(box.height + 36, 220)))
        let x = max(width / 2, min(box.midX, sheet.width - width / 2))
        let y = max(height / 2, min(box.minY + height / 2 - 7, sheet.height - height / 2))
        return TextEditor(text: input.text)
            .font(.system(size: min(28, max(16, fontSize))))
            .focused($focused)
            .frame(width: max(1, width - 8), height: max(1, height - 8))
            .padding(4)
            .background(Color.white)
            .overlay {
                RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 2)
                    .allowsHitTesting(false)
            }
            .accessibilityIdentifier("document-inline-input")
            .position(x: x, y: y)
            // The inspector's old text editor is leaving the hierarchy as
            // this one appears. Give SwiftUI a turn to attach the new field.
            // Only this edit can claim the request, once, even after resize.
            .task(id: input.request) { @MainActor in
                guard let token = input.request else { return }
                await Task.yield()
                guard !Task.isCancelled, input.takeFocus(token) else { return }
                if !focused { focused = true }
            }
    }
}
#endif
