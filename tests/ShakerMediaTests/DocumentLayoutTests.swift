import Foundation
import ShakerMedia
import Testing

struct DocumentLayoutTests {
    @Test func liveLayoutMatchesFreshPagesAndWarningsDuringEditsAndUndo() throws {
        let cache = Document.LayoutCache()
        func compare(_ document: Document) throws {
            #expect(try cache.pages(for: document) == document.layout())
            #expect(try cache.pdfWarnings(for: document) == document.pdfWarnings)
            #expect(try cache.pages(for: document) == document.layout())
        }
        var doc = Document.starter
        try compare(doc)
        doc.blocks[1] = .paragraph(.init(String(repeating: "Heading ", count: 120), kind: .heading))
        try compare(doc)
        doc.width = 355
        doc.pageNumbers = true
        try compare(doc)
        doc.blocks[1] = .paragraph(.init([TextRun("Notes", link: "https://example.org")]))
        doc.blocks.insert(.pageBreak, at: 3)
        try compare(doc)
        #expect(try !cache.pdfWarnings(for: doc).isEmpty)
        var broken = doc
        broken.blocks[0] = .paragraph(.init([TextRun("x", size: 900)]))
        #expect(throws: DocumentFailure.layout) { try cache.pages(for: broken) }
        #expect(throws: DocumentFailure.layout) { try cache.pdfWarnings(for: broken) }
        try compare(doc)
        try compare(.starter)
    }

    @Test func sampleFitsOnePageAndEveryElementHasAnOwner() throws {
        let sample = Document.starter
        let pages = try sample.layout()
        #expect(pages.count == 1)
        let page = try #require(pages.first)
        #expect(page.slide.elements.count == page.blockIndices.count)
        #expect(Set(page.blockIndices) == Set(sample.blocks.indices))
        #expect(page.slide.elements.allSatisfy {
            $0.x >= sample.margin && $0.y >= sample.margin &&
            $0.x + $0.width <= sample.width - sample.margin + 0.00001 &&
            $0.y + $0.height <= sample.height - sample.margin + 0.00001
        })
        #expect(sample.pdfWarnings.isEmpty)
        #expect(try sample.pdf().starts(with: Data("%PDF".utf8)))
    }

    @Test func longParagraphWrapsAcrossPagesWithStyle() throws {
        let paragraph = Document.Paragraph([TextRun(String(repeating: "MMMM ", count: 20), bold: true, color: 0xFF0000)])
        let document = Document(width: 100, height: 80, margin: 10, blocks: [.paragraph(paragraph)])
        let pages = try document.layout()
        #expect(pages.count == 5)
        let lines = pages.flatMap(\.slide.elements)
        #expect(lines.count == 20)
        #expect(lines.allSatisfy { $0.runs.first?.bold == true && $0.runs.first?.color == 0xFF0000 })
        #expect(pages.flatMap(\.blockIndices).allSatisfy { $0 == 0 })
        #expect(String(decoding: try document.pdf(), as: UTF8.self).contains("/Count 5"))
    }

    @Test func tableRowsStayTogetherAndListsRestart() throws {
        let row = [Document.Paragraph("Tea"), Document.Paragraph("Milk")]
        let item = Document.Block.paragraph(.init("List", kind: .number))
        let doc = Document(width: 124, height: 80, margin: 10, blocks: [
            item, item, .pageBreak, item, .table(.init([row, row, row])),
        ])
        let result = try doc.layout()
        #expect(result.count == 3)
        #expect(result[0].slide.elements.map(\.text) == ["1.", "List", "2.", "List"])
        #expect(result[1].slide.elements.first?.text == "1.")
        #expect(result[1].blockIndices == [3, 3, 4, 4, 4, 4])
        #expect(result[2].blockIndices == Array(repeating: 4, count: 8))
    }

    @Test func invalidOrUnresolvedDataCannotSilentlyExport() throws {
        let picture = Document(blocks: [.image(.init(Data(), width: 1024, height: 256, resource: "Resources/Art.png"))])
        #expect(try picture.layout()[0].slide.elements.first?.width == 504)
        #expect(throws: DocumentFailure.image) { try picture.pdf() }
        let huge = Document(blocks: [.paragraph(.init([TextRun("A", size: 900)]))])
        #expect(throws: DocumentFailure.layout) { try huge.pdf() }
        let tooMany = Document(blocks: Array(repeating: .pageBreak, count: 200))
        #expect(throws: DocumentFailure.layout) { try tooMany.layout() }
        #expect(throws: DocumentFailure.table) { try Document(blocks: [.table(.init([[]]))]).validate() }
        #expect(throws: DocumentFailure.style) {
            try Document(blocks: [.paragraph(.init([TextRun("x", size: .infinity)]))]).validate()
        }
    }
}

extension DocumentLayoutTests {
    @Test func pageLabelsAndLinksRemainPassive() throws {
        let link = TextRun("Read", link: "https://example.invalid/path?a=1&b=2")
        let doc = Document(blocks: [.paragraph(.init([link])), .pageBreak], header: "Proof", footer: "Review", pageNumbers: true)
        let pages = try doc.layout()
        #expect(pages[0].slide.elements[0].runs.first?.link == link.link)
        #expect(pages[0].blockIndices == [0, -1, -1, -1])
        #expect(pages[1].slide.elements.map(\.text) == ["Proof", "Review", "2"])
        #expect(doc.pdfWarnings.contains { $0.contains("Links") })
        #expect(!String(decoding: try doc.pdf(), as: UTF8.self).contains("example.invalid"))
        for url in ["javascript:void(0)", "file:///tmp/a", "https://", "https://user@example.invalid", "https://a\nb"] {
            #expect(!TextRun("Bad", link: url).isValid)
        }
    }
}
