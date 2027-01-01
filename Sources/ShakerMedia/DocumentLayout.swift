import Foundation

public extension Document {
    static var starter: Document {
        Document(blocks: [
            .paragraph(Paragraph([
                TextRun("FIELD NOTES     /     JUNE", size: 10, bold: true, color: 0x08756D),
            ])),
            .paragraph(Paragraph("The night garden", kind: .title)),
            .paragraph(Paragraph([
                TextRun("At dusk, the garden changes hands. ", font: "Times New Roman", size: 18, italic: true),
                TextRun("The last bees leave and the first moths arrive.", font: "Times New Roman", size: 18),
            ])),
            .paragraph(Paragraph("A watch by the gate", kind: .heading)),
            .paragraph(Paragraph([
                TextRun("We set two chairs beside the honeysuckle and waited. At "),
                TextRun("8:42 pm", bold: true, highlight: 0xFFE9AA),
                TextRun(", a moth hovered at the first open flower. Its wings made a faint sound like paper brushing paper."),
            ])),
            .table(Table([
                [Paragraph("Time"), Paragraph("Visitor"), Paragraph("Plant")],
                [Paragraph("8:42 pm"), Paragraph("Hawk moth"), Paragraph("Honeysuckle")],
                [Paragraph("9:10 pm"), Paragraph("Lacewing"), Paragraph("Yarrow")],
                [Paragraph("9:35 pm"), Paragraph("Tiger moth"), Paragraph("Jasmine")],
            ])),
            .paragraph(Paragraph("Next time", kind: .subheading)),
            .paragraph(Paragraph("Start a little earlier and record the last bee.", kind: .bullet)),
            .paragraph(Paragraph("Sketch each visitor beside its flower.", kind: .bullet)),
        ])
    }

    /// Each element maps to the originating block so a preview can select
    /// a paragraph even if it flows across a page boundary.
    func layout() throws -> [Page] {
        try paginate(reusing: nil).pages
    }

    /// Keep one successful preview per editor. Reflow still starts at the
    /// first block, so a wrapped line can move every following page. Only
    /// measurements of identical text boxes at the same position are reused.
    final class LayoutCache {
        private var previous: Document?
        private var pages: [Page] = []
        private var measures: [DocumentMeasure] = []
        private var warnings: [String]?

        public init() {}

        public func pages(for document: Document) throws -> [Page] {
            guard previous != document else { return pages }
            let result = try document.paginate(reusing: measures)
            previous = document
            pages = result.pages
            measures = result.measured
            warnings = nil
            return pages
        }

        public func pdfWarnings(for document: Document) throws -> [String] {
            let current = try pages(for: document)
            if let warnings { return warnings }
            let result = OfficePDF(width: document.width, height: document.height,
                                   slides: current.map(\.slide)).warnings
            warnings = result
            return result
        }
    }

    private func paginate(reusing measures: [DocumentMeasure]?) throws -> DocumentPager {
        try validate()
        var pager = DocumentPager(width: width - 2 * margin, height: height - 2 * margin,
                                  margin: margin, header: header, footer: footer, pageNumbers: pageNumbers,
                                  previous: measures)
        for (index, block) in blocks.enumerated() {
            try pager.place(block, at: index)
        }
        try pager.finishPage()
        return pager
    }

    func pdf() throws -> Data {
        try requirePictures()
        return try pageRenderer().data()
    }

    var pdfWarnings: [String] { (try? pageRenderer().warnings) ?? [] }

    private func pageRenderer() throws -> OfficePDF {
        try OfficePDF(width: width, height: height, slides: layout().map(\.slide))
    }

    internal func requirePictures() throws {
        for case let .image(picture) in blocks where picture.data.isEmpty {
            throw DocumentFailure.image
        }
    }
}

extension Document {
    static let labelHeight = 12.0
    static let pageNumberWidth = 24.0

    static func labelBox(_ text: String, width: Double) -> SlideElement {
        SlideElement(kind: .text, x: 0, y: 0, width: width, height: labelHeight,
                     text: text, fontSize: 10, alignment: .left, color: 0x526173)
    }

    /// The importer and Page setup use the same line width and glyphs as the pager.
    func fitsLabel(_ text: String, footer: Bool) -> Bool {
        guard !text.isEmpty else { return true }
        guard margin >= Self.labelHeight, text.utf8.count <= 1024, TextRun(text).isValid,
              !text.contains(where: \.isNewline) else { return false }
        let available = width - 2 * margin - (footer && pageNumbers ? Self.pageNumberWidth : 0)
        return !OfficeTextLayout(Self.labelBox(text, width: available)).clipped
    }
}

extension Document.Paragraph.Kind {
    var pointSize: Double {
        switch self {
        case .title: 32
        case .heading: 20
        case .subheading: 15
        default: 12
        }
    }

    var strong: Bool { self == .title || self == .heading || self == .subheading }
    var ink: UInt32 { self == .subheading ? 0x08756D : 0x1D2535 }
    var list: Bool { self == .bullet || self == .number }
}

private extension Document.Paragraph {
    func box(width: Double, height: Double, header: Bool = false) -> SlideElement {
        SlideElement(kind: .text, x: 0, y: 0, width: width, height: height,
                     fontSize: kind.pointSize, bold: kind.strong || header, alignment: alignment,
                     color: kind.ink, runs: runs)
    }
}

extension Document.Picture {
    func fitted(width: Double, height: Double) -> (width: Double, height: Double) {
        let scale = min(1, width / self.width, height / self.height)
        return (self.width * scale, self.height * scale)
    }
}

private struct DocumentMeasure {
    let box: SlideElement
    let layout: OfficeTextLayout
}

private struct DocumentPager {
    let width: Double
    let height: Double
    let margin: Double
    let header: String
    let footer: String
    let pageNumbers: Bool
    let previous: [DocumentMeasure]?
    var measured = [DocumentMeasure]()
    var pages: [Document.Page] = []
    var slide = Slide()
    var owners: [Int] = []
    var y = 0.0
    var number = 0

    mutating func measure(_ box: SlideElement, limit: Double) throws -> OfficeTextLayout {
        if let previous, previous.indices.contains(measured.count) {
            let entry = previous[measured.count]
            if entry.box == box && entry.layout.height <= limit {
                measured.append(entry)
                return entry.layout
            }
        }
        let layout = OfficeTextLayout(box, limit: limit)
        guard !layout.clipped else { throw DocumentFailure.layout }
        if previous != nil { measured.append(DocumentMeasure(box: box, layout: layout)) }
        return layout
    }

    mutating func finishPage() throws {
        guard pages.count < Document.pageLimit else { throw DocumentFailure.layout }
        let gutter = pageNumbers ? Document.pageNumberWidth : 0.0
        label(header, y: margin / 2, width: width)
        label(footer, y: height + margin * 1.5, width: width - gutter)
        if pageNumbers {
            label(String(pages.count + 1), y: height + margin * 1.5, width: width, right: true)
        }
        pages.append(Document.Page(slide: slide, blockIndices: owners))
        slide = Slide()
        owners = []
        y = 0
    }

    mutating func label(_ text: String, y: Double, width: Double, right: Bool = false) {
        guard !text.isEmpty else { return }
        var label = Document.labelBox(text, width: width)
        label.x = margin
        label.y = y - label.height / 2
        if right { label.alignment = .right }
        add(label, owner: -1)
    }

    mutating func reserve(_ space: Double) throws {
        guard space <= height + 0.00001 else { throw DocumentFailure.layout }
        if y + space > height + 0.00001 { try finishPage() }
    }

    mutating func add(_ element: SlideElement, owner: Int) {
        slide.elements.append(element)
        owners.append(owner)
    }

    mutating func place(_ block: Document.Block, at index: Int) throws {
        if case let .paragraph(para) = block, para.kind == .number { number += 1 }
        else { number = 0 }
        switch block {
        case .pageBreak:
            try finishPage()
        case .image(let picture):
            let size = picture.fitted(width: width, height: height)
            try reserve(size.height)
            let space = width - size.width
            let offset = picture.alignment == .left ? 0 : picture.alignment == .center ? space / 2 : space
            var box = SlideElement(kind: .image, x: margin + offset, y: margin + y,
                                   width: size.width, height: size.height, image: picture.data)
            if picture.data.isEmpty {
                box = SlideElement(kind: .rectangle, x: box.x, y: box.y, width: box.width,
                                   height: box.height, text: "Picture unavailable", fontSize: 12,
                                   alignment: .center, fill: 0xEDF1F4)
            }
            add(box, owner: index)
            y += size.height + 8
        case .paragraph(let paragraph):
            try placeParagraph(paragraph, at: index)
        case .table(let table):
            try placeTable(table, at: index)
        }
    }

    mutating func placeParagraph(_ paragraph: Document.Paragraph, at index: Int) throws {
        let kind = paragraph.kind
        let indent = kind.list ? (number > 99 ? 36.0 : 24.0) : 0.0
        var box = paragraph.box(width: width - indent, height: height)
        let layout = try measure(box, limit: height * Double(Document.pageLimit - pages.count))
        box.x = margin + indent
        if kind.strong && y > 0 { y += 6 }
        for (i, line) in layout.lines.enumerated() {
            let lineHeight = kind.list && i == 0 ? max(14.4, line.height) : line.height
            try reserve(lineHeight)
            if kind.list && i == 0 {
                add(SlideElement(kind: .text, x: margin, y: margin + y, width: indent - 4,
                                 height: lineHeight, text: kind == .bullet ? "•" : "\(number).",
                                 fontSize: 12, alignment: .right, color: kind.ink), owner: index)
            }
            box.y = margin + y
            box.height = lineHeight
            box.runs = layout.spans[line.spans].map(\.run)
            add(box, owner: index)
            y += lineHeight
        }
        y += kind.list ? 4 : 8
    }

    mutating func placeTable(_ table: Document.Table, at index: Int) throws {
        let cell = width / Double(table.rows[0].count)
        let padding = min(6, cell / 6)
        for (i, row) in table.rows.enumerated() {
            let header = i == 0 && table.header
            var boxes = [SlideElement]()
            var tallest = 0.0
            for paragraph in row {
                let box = paragraph.box(width: cell - 2 * padding, height: height, header: header)
                let layout = try measure(box, limit: box.textHeight)
                tallest = max(tallest, layout.height)
                boxes.append(box)
            }
            let rowHeight = tallest + 2 * padding
            try reserve(rowHeight)
            for (column, var box) in boxes.enumerated() {
                let x = margin + Double(column) * cell
                add(SlideElement(kind: .rectangle, x: x, y: margin + y, width: cell,
                                 height: rowHeight, fill: header ? 0xD9EBE9 : 0xFFFFFF,
                                 stroke: 0xB2C9C9, strokeWidth: 0.6), owner: index)
                box.x = x + padding
                box.y = margin + y + padding
                box.height = tallest
                add(box, owner: index)
            }
            y += rowHeight
        }
        y += 8
    }
}
