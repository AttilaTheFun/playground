#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerMedia
import SwiftUI

/// Find in source order, including table cells. Keep page furniture and
/// link destinations separate from the visible text being edited.
struct DocumentFind {
    typealias Article = ShakerMedia.Document

    struct Hit {
        let position: DocumentPosition
        let match: DocumentMatch

        var excerpt: String {
            let runs = match.after.runs
            let start = runs[..<match.range.lowerBound].map(\.text).joined().suffix(28)
            let end = runs[match.range.upperBound...].map(\.text).joined().prefix(28)
            return "\(start)[\(match.query)]\(end)"
        }
    }

    struct Revision {
        let value: Article
        let count: Int
    }

    let original: Article
    var query = "" {
        didSet {
            if query != oldValue { hit = nil; revision = nil }
        }
    }
    var replacement = "" { didSet { revision = nil } }
    var hit: Hit?
    var revision: Revision?

    private var positions: [DocumentPosition] {
        var list = [DocumentPosition]()
        for (index, block) in original.blocks.enumerated() {
            switch block {
            case .paragraph: list.append(.init(block: index))
            case .table(let table):
                for row in table.rows.indices {
                    for column in table.rows[row].indices {
                        list.append(.init(block: index, row: row, column: column))
                    }
                }
            default: break
            }
        }
        return list
    }

    mutating func advance() {
        let list = positions
        let start = hit.flatMap { list.firstIndex(of: $0.position) } ?? 0
        let offset = hit?.match.end ?? 0
        hit = nil
        revision = nil
        guard !query.isEmpty, !list.isEmpty else { return }
        // Visit the remainder of the current paragraph before wrapping.
        for step in 0...list.count {
            let point = list[(start + step) % list.count]
            let cursor = step == 0 ? offset : 0
            if let paragraph = point.paragraph(in: original),
               let match = DocumentMatch(query, in: paragraph, startingAt: cursor), match.end > cursor {
                hit = Hit(position: point, match: match)
                return
            }
        }
    }

    func replacing(_ selected: Hit) -> Article {
        var paragraph = selected.match.after
        paragraph.replaceText(replacement, in: selected.match.range)
        return selected.position.replacing(paragraph, in: original)
    }

    func replacingAll() throws -> Revision {
        var next = original
        var total = 0
        var budget = Article.textLimit
        for index in original.blocks.indices {
            switch original.blocks[index] {
            case .paragraph(var paragraph):
                total += try paragraph.replaceOccurrences(of: query, with: replacement, budget: &budget)
                next.blocks[index] = .paragraph(paragraph)
            case .table(var table):
                for row in table.rows.indices {
                    for column in table.rows[row].indices {
                        total += try table.rows[row][column].replaceOccurrences(of: query, with: replacement,
                                                                                budget: &budget)
                    }
                }
                next.blocks[index] = .table(table)
            default: break
            }
        }
        try next.validate()
        return Revision(value: next, count: total)
    }
}

private extension ShakerMedia.Document.Paragraph {
    /// Walk the original spans once. A replacement inherits the first
    /// matched character's style, even when it crosses a span boundary.
    mutating func replaceOccurrences(of needle: String, with replacement: String,
                                     budget: inout Int) throws -> Int {
        guard !needle.isEmpty else { return 0 }
        let input = text
        var found = input.range(of: needle)
        guard found != nil else { return 0 }
        var cursor = input.startIndex
        var count = 0
        let cost = replacement.utf8.count
        for index in runs.indices {
            var result = ""
            for scalar in runs[index].text.unicodeScalars {
                if let range = found {
                    if range.lowerBound == cursor {
                        guard cost <= budget else { throw DocumentFailure.limit }
                        budget -= cost
                        result += replacement
                        count += 1
                    }
                    if cursor < range.lowerBound { result.unicodeScalars.append(scalar) }
                    input.unicodeScalars.formIndex(after: &cursor)
                    if cursor == range.upperBound {
                        found = input.range(of: needle, range: cursor..<input.endIndex)
                    }
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
            runs[index].text = result
        }
        return count
    }
}

extension DocumentEditor {
    func findTools(_ current: DocumentFind) -> some View {
        let stale = current.original != source
        return Group {
            Text("Search paragraphs and table cells").font(.headline)
            TextField("Find", text: Binding(get: { current.query }, set: { find?.query = $0; issue = nil }))
                .textFieldStyle(.roundedBorder)
                .onSubmit { advanceSearch() }
                .accessibilityIdentifier("document-find-input")
            TextField("Replace with", text: Binding(get: { current.replacement }, set: { find?.replacement = $0 }))
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("document-replacement")
            if stale {
                Text("The document changed. Close Find and search again.")
                    .font(.callout).foregroundColor(.orange)
            } else {
                Button("Find Next") { advanceSearch() }
                    .disabled(current.query.isEmpty)
                    .accessibilityIdentifier("document-find-next")
                if let hit = current.hit {
                    Text("Block \(hit.position.block + 1)").font(.caption.bold())
                    Text(verbatim: hit.excerpt).font(.callout).lineLimit(5)
                        .accessibilityIdentifier("document-find-result")
                    Button("Replace") {
                        if commit(current.replacing(hit), from: current.original, at: hit.position) { find = nil }
                    }
                    .accessibilityIdentifier("document-replace")
                }
                Divider()
                if let revision = current.revision {
                    Text("Replace \(revision.count) matches throughout the document?")
                        .font(.subheadline)
                    Button("Replace All") {
                        if commit(revision.value, from: current.original, at: point) { find = nil }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("document-replace-all")
                } else {
                    Button("Review All Matches") {
                        do {
                            let revision = try current.replacingAll()
                            if revision.count == 0 { issue = "No matching text." }
                            else { find?.revision = revision; issue = nil }
                        } catch { issue = error.localizedDescription }
                    }
                    .disabled(current.query.isEmpty)
                    .accessibilityIdentifier("document-review-matches")
                }
                Text("Matches are case-sensitive. Leave the replacement blank to remove matched text.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
    }

    private func advanceSearch() {
        guard var search = find, search.original == source, !search.query.isEmpty else { return }
        search.advance()
        find = search
        if let hit = search.hit {
            selection = hit.position
            manualPage = nil
            issue = nil
        } else { issue = "No matching text." }
    }
}
#endif
