#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerMedia

/// The source block is the stable navigation unit, even when a paragraph
/// wraps across pages. Table cells and individual text runs are optional
/// refinements of that selection.
struct DocumentPosition: Equatable, Sendable {
    var block = 0
    var row = 0
    var column = 0
    var run: Int? { didSet { extent = 1 } }
    var extent = 1

    var range: Range<Int>? {
        run.map { $0..<($0 + extent) }
    }

    func clamped(to model: ShakerMedia.Document) -> Self {
        guard !model.blocks.isEmpty else { return Self() }
        var value = self
        value.block = min(max(block, 0), model.blocks.count - 1)
        if case .table(let table) = model.blocks[value.block] {
            value.row = min(max(row, 0), max(0, table.rows.count - 1))
            if table.rows.indices.contains(value.row) {
                value.column = min(max(column, 0), max(0, table.rows[value.row].count - 1))
            }
        } else {
            value.row = 0
            value.column = 0
        }
        if let range, let paragraph = value.paragraph(in: model),
           !range.isEmpty, range.lowerBound >= 0, range.upperBound <= paragraph.runs.count {
            return value
        }
        value.run = nil
        return value
    }

    func paragraph(in model: ShakerMedia.Document) -> ShakerMedia.Document.Paragraph? {
        guard model.blocks.indices.contains(block) else { return nil }
        switch model.blocks[block] {
        case .paragraph(let paragraph): return paragraph
        case .table(let table) where table.rows.indices.contains(row) && table.rows[row].indices.contains(column):
            return table.rows[row][column]
        default: return nil
        }
    }

    func replacing(_ paragraph: ShakerMedia.Document.Paragraph, in model: ShakerMedia.Document) -> ShakerMedia.Document {
        var copy = model
        guard model.blocks.indices.contains(block) else { return model }
        switch model.blocks[block] {
        case .paragraph: copy.blocks[block] = .paragraph(paragraph)
        case .table(var table) where table.rows.indices.contains(row) && table.rows[row].indices.contains(column):
            table.rows[row][column] = paragraph
            copy.blocks[block] = .table(table)
        default: break
        }
        return copy
    }

    private static func cellCount(_ block: Int, in page: ShakerMedia.Document.Page, before end: Int) -> Int {
        page.blockIndices.indices.prefix(end).reduce(0) { count, i in
            count + (page.blockIndices[i] == block && page.slide.elements[i].kind == .text ? 1 : 0)
        }
    }

    /// Pages contain one text element for each table cell in row-major order.
    static func target(in model: ShakerMedia.Document, pages: [ShakerMedia.Document.Page],
                       page: Int, element: Int) -> Self {
        let block = pages[page].blockIndices[element]
        var position = Self(block: block)
        guard model.blocks.indices.contains(block), case .table(let table) = model.blocks[block],
              let columns = table.rows.first?.count, columns > 0 else { return position }
        var cell = cellCount(block, in: pages[page], before: element)
        for p in pages.prefix(page) { cell += cellCount(block, in: p, before: p.blockIndices.count) }
        position.row = cell / columns
        position.column = cell % columns
        return position
    }

    func page(in pages: [ShakerMedia.Document.Page], model: ShakerMedia.Document) -> Int {
        guard model.blocks.indices.contains(block) else { return 0 }
        switch model.blocks[block] {
        case .table(let table):
            var skip = row * (table.rows.first?.count ?? 0) + column
            for (index, page) in pages.enumerated() {
                skip -= Self.cellCount(block, in: page, before: page.blockIndices.count)
                if skip < 0 { return index }
            }
            return 0
        case .pageBreak:
            var previous = block - 1
            while previous >= 0 && model.blocks[previous] == .pageBreak { previous -= 1 }
            let start = previous < 0 ? 0 : pages.lastIndex { $0.blockIndices.contains(previous) } ?? 0
            return min(start + block - previous, max(0, pages.count - 1))
        default:
            return pages.firstIndex { $0.blockIndices.contains(block) } ?? 0
        }
    }
}

extension ShakerMedia.Document.Paragraph {
    /// TextEditor supplies the new plain string. Compare the changed range
    /// in Unicode scalars, keeping both untouched sides in their own styles.
    @discardableResult
    mutating func replaceText(_ value: String, in range: Range<Int>?) -> Int {
        if let range {
            var fragment = ShakerMedia.Document.Paragraph(Array(runs[range]))
            fragment.replaceText(value, in: nil)
            runs.replaceSubrange(range, with: fragment.runs)
            return fragment.runs.count
        }
        runs = TextRun.replacing(runs, with: value)
        return runs.count
    }

    mutating func format(_ range: Range<Int>?, apply: (inout TextRun) -> Void) {
        if runs.isEmpty { runs = [TextRun("")] }
        for index in range ?? runs.indices { apply(&runs[index]) }
    }
}

/// A selection may cross a style or link boundary. Split only its two ends
/// and retain all styling inside it. Repeated searches start from the same
/// source paragraph, so skipped matches do not leave fragmented runs.
struct DocumentMatch {
    let before: ShakerMedia.Document.Paragraph
    let after: ShakerMedia.Document.Paragraph
    let range: Range<Int>
    let end: Int
    let query: String

    init?(_ query: String, in paragraph: ShakerMedia.Document.Paragraph, startingAt start: Int) {
        guard let found = TextRun.select(query, in: paragraph.runs, startingAt: start) else { return nil }
        before = paragraph
        after = .init(found.runs, kind: paragraph.kind, alignment: paragraph.alignment)
        range = found.range
        end = found.end
        self.query = query
    }
}
#endif
