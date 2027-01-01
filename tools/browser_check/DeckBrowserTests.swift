import Foundation
import ShakerMedia
import Testing

extension EditorBrowserTests {
    @Test func presentationReviewsAnImportBeforeSavingAndExporting() throws {
        try withBrowserEditor { editor, work in
            let input = Deck(slides: [
                Slide(background: 0x214883, elements: [
                    .init(kind: .text, x: 60, y: 70, width: 640, height: 130, text: "Lake", fontSize: 52,
                          bold: true, color: 0xFFFFFF),
                ], notes: "Private speaker note"),
                Slide(elements: [
                    .init(kind: .text, x: 40, y: 70, width: 600, height: 100, text: "Forest"),
                ]),
            ])
            let file = work.appendingPathComponent("Field.pptx")
            let data = try input.pptx()
            try data.write(to: file)
            let app = OfficeBrowser(editor: editor, work: work, owner: "deck", entry: "Presentation")
            try app.checkSlides(input, file: file)
            #expect(try Data(contentsOf: file) == data)
        }
    }
}

private extension OfficeBrowser {
    func checkSlides(_ input: Deck, file: URL) throws {
        try create("Slide Deck", named: "Slide Lab")
        try choose(file)
        try hit("slide-2")
        try editor.wait("document.body.innerText.includes('Previewing slide 2 of 2')", for: "second incoming slide")
        try hit("import-cancel")
        try editor.wait("\(node("slide-3")) && !\(node("review"))", for: "cancel keeps the entire original")
        try choose(file)
        try hit("import-replace")
        try editor.wait("!\(node("slide-3")) && \(node("canvas"))", for: "two slides after replacement")
        try undo()
        try editor.wait(node("slide-3"), for: "one Undo restores three slides")
        try redo()
        try editor.wait("!\(node("slide-3"))", for: "Redo restores the presentation")
        try hit("duplicate-slide")
        try editor.wait(node("slide-3"), for: "duplicate first slide")
        try hit("present")
        try hit("next")
        try editor.wait("\(node("projection"))?.innerText.includes('Forest')", for: "last slide")
        #expect(try page.evaluate("document.body.innerText.includes('Private speaker note')") as? Bool == false)
        try hit("end")
        try files("pptx")
        let expected = try input.applying(.duplicateSlide, at: .init()).deck
        #expect(try Deck.importingPowerPoint(download("Presentation.pptx")).deck == expected)
        #expect(try download("Presentation.pdf") == expected.pdf())
        try reopen()
        try editor.wait("\(node("slide-3")) && \(node("canvas"))?.innerText.includes('Lake')",
                        for: "imported slides persisted")
        try styleTitle(in: expected)
    }

    func styleTitle(in original: Deck) throws {
        try observeSaves()
        try hit("objects")
        try hit("object-1")
        try hit("style-words")
        try editor.click(#"input[placeholder="Find words"]"#)
        try page.send("Input.insertText", ["text": "La"])
        try hit("words-find")
        try hit("style-italic")
        try hit("style-underline")
        #expect(try page.evaluate("window.savedSources.length") as? Int == 0)
        try hit("words-apply")
        let styled = try Deck(swiftSource: saved(1))
        let title = styled.slides[0].elements[0]
        #expect(title.text == "Lake" && title.bold)
        try #require(title.runs.map(\.text) == ["La", "ke"])
        #expect(title.runs[0].italic == true && title.runs[0].underline == true)
        #expect(title.runs[1].italic != true && title.runs[1].underline != true)
        #expect(styled.slides.dropFirst() == original.slides.dropFirst())
        try undo()
        #expect(try Deck(swiftSource: saved(2)) == original)
        try redo()
        #expect(try Deck(swiftSource: saved(3)) == styled)

        try hit("slide-1")
        try hit("objects")
        try hit("object-1")
        try hit("edit-text")
        let field = control("text-input") + " textarea"
        try editor.click(field)
        try editor.wait("document.activeElement.matches(\"\(field)\")", for: "slide title to receive keyboard focus")
        let extra = "A very long title that needs smaller letters in its original frame "
        try page.send("Input.insertText", ["text": extra])
        try editor.wait("document.activeElement.value?.includes(\(try editor.literal(extra)))", for: "title draft")
        try hit("text-apply")
        let longer = try Deck(swiftSource: saved(4))
        let overflow = longer.slides[0].elements[0]
        #expect(overflow.text.contains(extra))
        #expect(OfficeTextLayout(overflow).clipped)
        try hit("fit-text")
        let fitted = try Deck(swiftSource: saved(5))
        #expect(fitted.slides[0].elements[0] == overflow.fittingText())
        try editor.wait("!\(node("text-overflow"))", for: "the whole title to fit")
        try undo()
        #expect(try Deck(swiftSource: saved(6)) == longer)
    }
}
