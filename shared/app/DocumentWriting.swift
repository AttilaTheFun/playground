#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerMedia
import SwiftUI

extension DocumentEditor {
    @ViewBuilder var writing: some View {
        let at = point
        let original = model
        if original.blocks.indices.contains(at.block) {
            navigation(at, count: original.blocks.count)
            switch original.blocks[at.block] {
            case .paragraph(let paragraph):
                paragraphTools(paragraph, at: at, in: original)
            case .table(let table):
                cellTools(table, at: at, in: original)
                if let paragraph = at.paragraph(in: original) {
                    paragraphTools(paragraph, at: at, in: original)
                }
            case .image(let picture):
                pictureTools(picture, at: at, in: original)
            case .pageBreak:
                Text("Page break").font(.headline)
                Text("The next paragraph starts on a new page.").font(.callout).foregroundColor(.secondary)
            }
            Divider()
            arrangeTools(at, in: original).disabled(busy)
        } else {
            Button("Create Paragraph") { insert([.paragraph(.init(""))], in: original, after: at) }
        }
    }

    private func navigation(_ at: DocumentPosition, count: Int) -> some View {
        HStack {
            Button("Prev") { choose(.init(block: at.block - 1)) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(at.block == 0)
                .accessibilityIdentifier("document-previous-block")
            Spacer(minLength: 0)
            Text("\(at.block + 1) of \(count)").font(.caption).foregroundColor(.secondary)
                .accessibilityIdentifier("document-block-count")
            Spacer(minLength: 0)
            Button("Next") { choose(.init(block: at.block + 1)) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(at.block + 1 == count)
                .accessibilityIdentifier("document-next-block")
            Button("Find") { find = DocumentFind(original: source); issue = nil }
                .accessibilityIdentifier("document-find")
        }
        .disabled(busy)
    }

    private func paragraphTools(_ paragraph: Article.Paragraph, at: DocumentPosition, in original: Article) -> some View {
        let selection = at.range
        let initial = selection.map { paragraph.runs[$0].map(\.text).joined() } ?? paragraph.text
        func update(_ change: (inout Article.Paragraph) -> Void) {
            var value = paragraph
            change(&value)
            let next = at.replacing(value, in: original)
            if draft != nil { stageChange(next, original: original) }
            else { commit(next, from: original, at: at) }
        }
        return Group {
            HStack {
                Text(verbatim: paragraph.kind.rawValue.capitalized)
                    .font(.headline)
                Spacer()
                if !onPaper {
                    Button(showFormat ? "Close Format" : "Format") { showFormat.toggle() }
                        .accessibilityIdentifier("document-format")
                }
            }
            if onPaper {
                Text(flow ? "Press Return for a new paragraph. Apply to update the pages." :
                     "Return adds a line within this paragraph. Apply to update the page.")
                    .font(.callout).foregroundColor(.secondary)
                Button("Edit Here") { leavePaper() }
                    .accessibilityIdentifier("document-edit-here")
            } else {
                if paragraph.runs.count > 1 { runNavigation(paragraph, at: at) }
                TextEditor(text: Binding(get: { initial }, set: { value in
                    var replacement = paragraph
                    var target = at
                    let extent = replacement.replaceText(value, in: selection)
                    if selection != nil { target.extent = extent }
                    stageChange(at.replacing(replacement, in: original), original: original, at: target)
                }))
                .frame(height: 116).padding(5)
                .overlay {
                    RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.45))
                        .allowsHitTesting(false)
                }
                .accessibilityIdentifier("document-text-input")
            }
            if !onPaper && showFormat {
                phraseTools(paragraph, at: at, in: original)
                formatTools(paragraph, run: selection, update: update)
            } else {
                if !onPaper && !busy, case .paragraph = original.blocks[at.block] {
                    Button("Write on Page") { writeOnPage(at) }
                        .accessibilityIdentifier("document-write-on-page")
                }
                styleChoices(paragraph, update: update)
                HStack {
                    Button("New Paragraph") {
                        insert([.paragraph(.init(""))], in: original, after: at)
                    }
                    .disabled(busy)
                    .accessibilityIdentifier("document-new-paragraph")
                    Spacer()
                    Button("Add Run") { newRun(paragraph, at: at, in: original) }
                        .disabled(busy)
                        .accessibilityIdentifier("document-add-run")
                }
            }
        }
    }

    private func phraseTools(_ paragraph: Article.Paragraph, at: DocumentPosition, in original: Article) -> some View {
        let previous = match.flatMap { item in
            item.query == phrase && item.after == paragraph && item.range == at.range ? item : nil
        }
        let cursor = at.range.flatMap { selected -> Int? in
            guard !phrase.isEmpty, paragraph.runs[selected].map(\.text).joined() == phrase else { return nil }
            return paragraph.runs.prefix(selected.upperBound).reduce(0) { $0 + $1.text.unicodeScalars.count }
        }
        return HStack(spacing: 6) {
            TextField("Word or phrase", text: $phrase)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("document-phrase")
            Button(cursor == nil ? "Select" : "Next Match") {
                let start = previous?.end ?? cursor ?? 0
                guard let item = DocumentMatch(phrase, in: previous?.before ?? paragraph, startingAt: start) else {
                    issue = "No match in this paragraph."
                    return
                }
                var target = at
                target.run = item.range.lowerBound
                target.extent = item.range.count
                match = item
                stageChange(at.replacing(item.after, in: original), original: original, at: target)
            }
            .disabled(phrase.isEmpty)
            .accessibilityIdentifier("document-select-phrase")
        }
    }

    private func runNavigation(_ paragraph: Article.Paragraph, at: DocumentPosition) -> some View {
        let count = paragraph.runs.count
        let i = at.run ?? -1
        let next = at.range?.upperBound ?? 0
        let position = at.extent > 1 ? "\(i + 1)–\(next)" : "\(i + 1)"
        return HStack(spacing: 6) {
            Button("All Text") { selection.run = nil }
                .disabled(at.run == nil)
                .accessibilityIdentifier("document-all-runs")
            Spacer(minLength: 0)
            Button("‹") { selection.run = i - 1 }
                .disabled(i < 1)
                .accessibilityLabel("Previous run")
                .accessibilityIdentifier("document-previous-run")
            Text(i < 0 ? "\(count) runs" : "\(position) / \(count)").font(.caption)
            Button("›") { selection.run = next }
                .disabled(next >= count)
                .accessibilityLabel("Next run")
                .accessibilityIdentifier("document-next-run")
        }
    }

    private func newRun(_ paragraph: Article.Paragraph, at: DocumentPosition, in original: Article) {
        var updated = paragraph
        var target = at
        let i = at.range?.upperBound ?? updated.runs.count
        updated.runs.insert(TextRun(""), at: i)
        target.run = i
        stageChange(at.replacing(updated, in: original), original: original, at: target)
        showFormat = true
    }

    private func arrangeTools(_ at: DocumentPosition, in original: Article) -> some View {
        let index = at.block
        func move(_ delta: Int) {
            var next = original
            next.blocks.swapAt(index, index + delta)
            commit(next, from: original, at: .init(block: index + delta))
        }
        return Group {
            Text("Arrange").font(.subheadline.bold())
            HStack(spacing: 6) {
                Button("Move Up") { move(-1) }.disabled(index == 0)
                    .accessibilityIdentifier("document-move-up")
                Button("Down") { move(1) }.disabled(index + 1 == original.blocks.count)
                    .accessibilityIdentifier("document-move-down")
                Button("Copy") {
                    // Leave inbound links pointing to the original bookmark.
                    var copy = original.blocks[index]
                    switch copy {
                    case .paragraph(var paragraph):
                        paragraph.bookmark = nil
                        copy = .paragraph(paragraph)
                    case .table(var table):
                        for r in table.rows.indices {
                            for c in table.rows[r].indices { table.rows[r][c].bookmark = nil }
                        }
                        copy = .table(table)
                    default: break
                    }
                    insert([copy], in: original, after: at)
                }
                    .accessibilityLabel("Duplicate block")
                    .accessibilityIdentifier("document-duplicate")
            }
            Button("Delete Block") {
                var next = original
                next.blocks.remove(at: index)
                if next.blocks.isEmpty { next.blocks = [.paragraph(.init(""))] }
                commit(next, from: original, at: .init(block: index))
            }
            .foregroundColor(.red)
            .accessibilityIdentifier("document-delete")
        }
    }
}
#endif
