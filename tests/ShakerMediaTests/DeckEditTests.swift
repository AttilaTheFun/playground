import Foundation
import ShakerMedia
import Testing

@Test func deckEditsRetainNotesAndSelectionAcrossReorderingAndSourceEdits() throws {
    let original = Deck.starter
    let title = try #require(original.slides[0].elements.firstIndex { $0.text == "Blue hour" })
    let copy = try original.applying(.duplicate, at: .init(element: title))
    #expect(copy.selection == .init(element: title + 1))
    var item = copy.deck.slides[0].elements[title + 1]
    #expect(item.x != original.slides[0].elements[title].x)
    item.text = "A different light"
    item.rotation = -15
    let typed = try copy.deck.applying(.replace(item), at: copy.selection)
    let moved = try typed.deck.applying(.move(to: 0), at: typed.selection)
    #expect(moved.deck.slides[0].elements[0] == item)
    let page = try moved.deck.applying(.moveSlide(to: 2), at: moved.selection)
    #expect(page.selection == .init(slide: 2, element: 0))
    let restored = try Deck(swiftSource: page.deck.swiftSource())
    #expect(restored == page.deck)
    #expect(restored.slides[2].notes == original.slides[0].notes)
    let removed = try restored.applying(.delete, at: page.selection)
    #expect(removed.selection == .init(slide: 2))
    let final = try removed.deck.applying(.moveSlide(to: 0), at: removed.selection)
    #expect(final.deck == original)
}

@Test func deckImportAllowsInsertFitAndReplaceWithoutChangingOriginal() throws {
    let original = Deck(slides: [Slide(notes: "Keep")])
    let sample = Deck(width: 100, height: 100, slides: [
        .init(background: 0x003300, elements: [
            .init(kind: .text, x: 0, y: 10, width: 100, height: 50, text: "Hello", fontSize: 10, bold: true),
        ], notes: "Words"),
    ])
    let source = try Deck.importingPowerPoint(sample.pptx()).deck
    let insertion = try original.applying(.insertSlides(source), at: .init())
    let item = insertion.deck.slides[1].elements[0]
    #expect(insertion.deck.slides[0] == original.slides[0])
    #expect(insertion.selection == .init(slide: 1))
    #expect(item.x == 210 && item.y == 54)
    #expect(item.width == 540 && item.height == 270)
    #expect(item.bold && item.fontSize == 54)
    #expect(insertion.deck.slides[1].notes == "Words")
    let replaced = try original.applying(.replaceSlides(source), at: .init())
    #expect(replaced.deck == sample)
    let duplicate = try insertion.deck.applying(.duplicateSlide, at: insertion.selection)
    let annotated = try duplicate.deck.applying(.notes("New"), at: duplicate.selection)
    #expect(annotated.deck.slides.map(\.notes) == ["Keep", "Words", "New"])
    let deleted = try annotated.deck.applying(.deleteSlide, at: annotated.selection)
    #expect(deleted.deck == insertion.deck && deleted.selection == insertion.selection)
}

@Test func deckEditsRejectBadSelectionsAndOverBudgetChanges() throws {
    let blank = Deck()
    #expect(throws: DeckFailure.selection) { try blank.applying(.delete, at: .init(element: 1)) }
    #expect(throws: DeckFailure.selection) { try blank.applying(.moveSlide(to: -1), at: .init()) }
    #expect(throws: DeckFailure.slideCount) { try blank.applying(.deleteSlide, at: .init()) }
    #expect(throws: DeckFailure.color) { try blank.applying(.background(0xFF000000), at: .init()) }
    let full = Deck(slides: Array(repeating: Slide(), count: Deck.slideLimit))
    #expect(throws: DeckFailure.slideCount) { try blank.applying(.insertSlides(full), at: .init()) }
    #expect(Deck.Selection(slide: 1, element: 3).clamped(to: blank) == .init())
    #expect(throws: DeckFailure.image) { try blank.picture(Data("not a picture".utf8)) }
    let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR42mM8reDDwMDAxMDAwMDAAAAPPQE74DX0iAAAAABJRU5ErkJggg=="))
    let photo = try blank.picture(png)
    #expect(photo.width == photo.height)
    #expect(photo.x + photo.width / 2 == blank.width / 2)
    #expect(photo.y + photo.height / 2 == blank.height / 2)
    let painted = try blank.applying(.insert(photo), at: .init())
    #expect(painted.selection == .init(element: 0))
    #expect(try Deck(swiftSource: painted.deck.swiftSource()) == painted.deck)
}

@Test func insertingSlidesReportsTheWarningLimitSeparatelyFromText() throws {
    let warnings = (1...256).map { "Warning \($0)" }
    let full = Deck(warnings: warnings)
    let repeated = Deck(warnings: ["Warning 1"])
    let insertion = try full.applying(.insertSlides(repeated), at: .init())
    #expect(insertion.deck.warnings == warnings)
    let extra = Deck(warnings: ["Unrecognized shape"])
    #expect(throws: DeckFailure.warningCount) { try full.applying(.insertSlides(extra), at: .init()) }
    #expect(DeckFailure.warningCount.errorDescription?.contains("256 import warnings") == true)
}
