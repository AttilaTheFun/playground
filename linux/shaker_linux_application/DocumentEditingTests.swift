import ShakerMedia
import Testing

@Test(arguments: [false, true])
func selectingAndReplacingWordsPreservesHeadingBookmark(linked: Bool) throws {
    let title = Document.Paragraph("The first draft", kind: .heading, alignment: .center, bookmark: "Draft")
    var document = Document(blocks: [.paragraph(title)])
    if linked {
        document.blocks.append(.paragraph(.init([TextRun("See draft", link: "#bookmark:Draft")])))
    }
    let selection = try #require(DocumentMatch("first", in: title, startingAt: 0))
    let position = DocumentPosition()
    var formatted = selection.after
    formatted.format(selection.range) { $0.italic = true }
    var updated = selection.after
    updated.replaceText("next", in: selection.range)
    #expect(formatted.text == "The first draft")
    #expect(formatted.runs.filter { $0.italic == true }.map(\.text) == ["first"])
    #expect(updated.text == "The next draft")
    for paragraph in [formatted, updated] {
        #expect(paragraph.bookmark == "Draft")
        #expect(paragraph.kind == .heading)
        #expect(paragraph.alignment == .center)
        let edited = position.replacing(paragraph, in: document)
        #expect(try edited.layout().count == 1)
        #expect(try Document(swiftSource: edited.swiftSource()) == edited)
    }
}
