#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerMedia
import SwiftUI

extension DocumentEditor {
    @discardableResult
    func insert(_ blocks: [Article.Block], in original: Article, after at: DocumentPosition,
                warnings: [String] = []) -> Bool {
        var value = original
        let start = min(at.block + 1, original.blocks.count)
        value.blocks.insert(contentsOf: blocks, at: start)
        for warning in warnings where !value.warnings.contains(warning) { value.warnings.append(warning) }
        return commit(value, from: original, at: .init(block: start))
    }

    var insertTools: some View {
        let original = model
        let at = point
        return Group {
            Text("Insert after block \(at.block + 1)").font(.headline)
            ForEach(Article.Paragraph.Kind.allCases, id: \.rawValue) { kind in
                Button(kind == .body ? "Paragraph" : kind.rawValue.capitalized) {
                    insert([.paragraph(.init("", kind: kind))], in: original, after: at)
                }
                .accessibilityIdentifier("document-insert-\(kind.rawValue)")
            }
            Divider()
            HStack {
                Button("Table") {
                    let table = Article.Table([
                        [.init("Name"), .init("Value")],
                        [.init(""), .init("")],
                        [.init(""), .init("")],
                    ])
                    insert([.table(table)], in: original, after: at)
                }
                .accessibilityIdentifier("document-insert-table")
                Button("Page Break") { insert([.pageBreak], in: original, after: at) }
                    .accessibilityIdentifier("document-insert-break")
            }
            Button("Paste Paragraphs…") {
                pasteStart = Draft(original: original, at: at, working: original)
                paste = ""
            }
                .accessibilityIdentifier("document-paste")
            OfficeImportButton(label: "Choose Picture…", format: .image, owner: "document") { data in
                do {
                    let dimensions = try SlideElement.imageSize(data)
                    let w = Double(dimensions.width), h = Double(dimensions.height)
                    let scale = min(1, (original.width - original.margin * 2) / w, (original.height - original.margin * 2) / h)
                    let picture = Article.Picture(data, width: w * scale, height: h * scale)
                    insert([.image(picture)], in: original, after: at)
                } catch { issue = error.localizedDescription }
            }
            .accessibilityIdentifier("document-insert-picture")
            Text("PNG or JPEG up to 4 MiB.").font(.caption).foregroundColor(.secondary)
        }
    }

    var pasteTools: some View {
        let original = pasteStart?.original ?? model
        let at = pasteStart?.at ?? point
        return Group {
            Text("Each line becomes an editable paragraph.")
                .font(.callout).foregroundColor(.secondary)
            TextEditor(text: Binding(get: { paste ?? "" }, set: { paste = $0 }))
                .frame(height: 180).padding(5)
                .overlay {
                    RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.45))
                        .allowsHitTesting(false)
                }
                .accessibilityIdentifier("document-paste-input")
            Button("Insert Paragraphs") {
                guard let text = paste, !text.isEmpty else { return }
                let lines = text.split(maxSplits: Article.blockLimit, omittingEmptySubsequences: false,
                                       whereSeparator: \.isNewline)
                guard text.utf8.count <= Article.textLimit, lines.count + original.blocks.count <= Article.blockLimit else {
                    issue = DocumentFailure.limit.localizedDescription
                    return
                }
                if insert(lines.map { .paragraph(.init(String($0))) }, in: original, after: at) {
                    paste = nil
                    pasteStart = nil
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(paste?.isEmpty != false)
            .accessibilityIdentifier("document-paste-apply")
        }
    }

    func pictureTools(_ picture: Article.Picture, at: DocumentPosition, in original: Article) -> some View {
        func change(_ edit: (inout Article.Picture) -> Void) {
            var replacement = picture
            edit(&replacement)
            var next = original
            next.blocks[at.block] = .image(replacement)
            commit(next, from: original, at: at)
        }
        func resize(_ factor: Double) {
            change { $0.width *= factor; $0.height *= factor }
        }
        let scale = min((original.width - 2 * original.margin) / picture.width,
                        (original.height - 2 * original.margin) / picture.height)
        return Group {
            Text("Picture").font(.headline)
            Text("\(Int(picture.width.rounded())) × \(Int(picture.height.rounded())) pt").font(.subheadline)
            HStack {
                Button("Smaller") { resize(0.8) }
                Button("Larger") { resize(min(1.25, scale)) }.disabled(scale <= 1)
                Button("Fit") { resize(scale) }
            }
            HStack(spacing: 5) {
                ForEach(SlideElement.Alignment.allCases, id: \.rawValue) { alignment in
                    choice(alignment.rawValue.capitalized, selected: picture.alignment == alignment,
                           id: "align-\(alignment.rawValue)") { change { $0.alignment = alignment } }
                }
            }
        }
    }

    func cellTools(_ table: Article.Table, at: DocumentPosition, in original: Article) -> some View {
        let rows = table.rows.count
        let columns = table.rows.first?.count ?? 0
        func move(_ row: Int, _ column: Int) {
            manualPage = nil
            selection = .init(block: at.block, row: row, column: column)
        }
        func update(_ edit: (inout Article.Table) -> Void) {
            var value = table
            edit(&value)
            var next = original
            next.blocks[at.block] = .table(value)
            commit(next, from: original, at: at)
        }
        return Group {
            HStack {
                Text("Table").font(.headline)
                Spacer()
                choice("Header", selected: table.header, id: "table-header") { update { $0.header.toggle() } }
            }
            HStack {
                Text("Row \(at.row + 1) of \(rows)").font(.subheadline)
                Spacer()
                Button("‹") { move(at.row - 1, at.column) }.disabled(at.row == 0).accessibilityLabel("Previous row")
                Button("›") { move(at.row + 1, at.column) }.disabled(at.row + 1 == rows)
                    .accessibilityLabel("Next row").accessibilityIdentifier("document-next-row")
                Button("+") { update { $0.rows.insert(Array(repeating: .init(""), count: columns), at: at.row + 1) } }
                    .accessibilityLabel("Add row").accessibilityIdentifier("document-add-row")
                Button("−") { update { $0.rows.remove(at: at.row) } }.disabled(rows < 2)
                    .accessibilityLabel("Delete row")
            }
            HStack {
                Text("Column \(at.column + 1) of \(columns)").font(.subheadline)
                Spacer()
                Button("‹") { move(at.row, at.column - 1) }.disabled(at.column == 0).accessibilityLabel("Previous column")
                Button("›") { move(at.row, at.column + 1) }.disabled(at.column + 1 == columns)
                    .accessibilityLabel("Next column").accessibilityIdentifier("document-next-column")
                Button("+") {
                    update { value in
                        for i in value.rows.indices { value.rows[i].insert(.init(""), at: at.column + 1) }
                    }
                }
                .disabled(columns >= 16)
                .accessibilityLabel("Add column").accessibilityIdentifier("document-add-column")
                Button("−") {
                    update { value in
                        for i in value.rows.indices { value.rows[i].remove(at: at.column) }
                    }
                }
                .disabled(columns < 2)
                .accessibilityLabel("Delete column")
            }
        }
        .disabled(busy)
    }
}
#endif
