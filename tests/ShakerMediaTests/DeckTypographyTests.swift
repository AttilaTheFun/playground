import ShakerMedia
import Testing

@Test func fitAChangedTitleWithoutCroppingOrFlatteningItsStyles() throws {
    let title = SlideElement(kind: .text, x: 55, y: 75, width: 432, height: 108,
                             fontSize: 80, bold: true, runs: [
        TextRun("Blue "), TextRun("hour", italic: true, underline: true),
        TextRun(" in winter", size: 40, link: "https://example.org/"),
    ], textInsets: .init(left: 8, top: 5, right: 8, bottom: 5))
    #expect(OfficeTextLayout(title).clipped)
    let fitted = try #require(title.fittingText())
    #expect(fitted.fontSize < title.fontSize && fitted.fontSize > 20)
    #expect(abs(try #require(fitted.runs[2].size) * 2 - fitted.fontSize) < 0.02)
    var restored = fitted
    restored.fontSize = title.fontSize
    restored.runs[2].size = 40
    #expect(restored == title)
    #expect(!OfficeTextLayout(fitted).clipped && fitted.fittingText() == fitted)
    let deck = Deck(slides: [Slide(elements: [fitted])])
    #expect(try Deck(swiftSource: deck.swiftSource()) == deck)
    let reopened = try Deck.importingPowerPoint(deck.pptx()).deck
    #expect(reopened.slides[0].elements[0] == fitted)
    #expect(!OfficeTextLayout(reopened.slides[0].elements[0]).clipped)
    var tiny = title
    tiny.width = tiny.textInsets.left
    #expect(tiny.fittingText() == nil)
    tiny.textInsets = .init()
    tiny.height = 1.2
    #expect(tiny.fittingText() == nil)
}

@Test func textBoxChangesRespectLinksAndOtherImportedFormatting() throws {
    var box = SlideElement(kind: .text, x: 1, y: 2, width: 480, height: 134, fontSize: 18, runs: [
        TextRun("One ", size: 28, bold: false, italic: true, color: 0x6282AA),
        TextRun("two.", bold: true, link: "https://example.org/"),
    ])
    #expect(box.textStyle().bold == false)
    #expect(box.textStyle().size == 28)
    box.styleText(.bold(true))
    #expect(box.bold && box.textStyle().bold == true && box.runs.allSatisfy { $0.bold == nil })
    #expect(box.runs[0].size == 28 && box.runs[0].color == 0x6282AA && box.runs[0].italic == true)
    box.styleText(.color(0xDD7628))
    box.styleText(.underline(false))
    box.styleText(.size(20))
    #expect(box.runs[0].color == nil && box.runs[0].size == nil && box.fontSize == 20)
    #expect(box.runs[1] == TextRun("two.", underline: false, color: 0xDD7628, link: "https://example.org/"))
    box.replaceText("Three two.")
    #expect(box.runs[0].text == "Three " && box.runs[0].italic == true)
    #expect(box.runs[1].link == "https://example.org/")
}

@Test func styleOnlyTheSecondOccurrenceAcrossMixedRuns() throws {
    let original = SlideElement(kind: .text, x: 1, y: 1, width: 600, height: 130,
                                runs: [TextRun("🌇 Lake • La", italic: true),
                                       TextRun("ke", bold: true), TextRun(" sunset")])
    let first = try #require(SlideElement.Words("Lake", in: original))
    var second = try #require(SlideElement.Words("Lake", in: original, startingAt: first.end))
    #expect(second.element == original)
    #expect(second.excerpt == "🌇 Lake • [Lake] sunset")
    #expect(second.style.bold == false && second.style.italic == false)
    second.apply(.color(0x1359AE))
    second.apply(.strike(true))
    let box = second.element
    #expect(box.text == original.text)
    #expect(box.runs == [
        TextRun("🌇 Lake • ", italic: true),
        TextRun("La", italic: true, strike: true, color: 0x1359AE),
        TextRun("ke", bold: true, strike: true, color: 0x1359AE),
        TextRun(" sunset"),
    ])
    let deck = Deck(slides: [Slide(elements: [box])])
    #expect(try Deck(swiftSource: deck.swiftSource()) == deck)
    #expect(try Deck.importingPowerPoint(deck.pptx()).deck == deck)
    #expect(SlideElement.Words("Lake", in: box, startingAt: second.end)?.end == first.end)
}

@Test func stylingAWordCreatesOnlyTheNeededSpans() throws {
    let box = SlideElement(kind: .text, x: 0, y: 0, width: 340, height: 160, text: "Light falls")
    var selection = try #require(SlideElement.Words("Light", in: box))
    #expect(selection.element.runs.isEmpty)
    selection.apply(.underline(true))
    #expect(selection.element.runs == [TextRun("Light", underline: true), TextRun(" falls")])
    #expect(SlideElement.Words("", in: box) == nil)
    #expect(SlideElement.Words("unknown", in: box) == nil)
}
