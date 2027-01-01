import Foundation
import ShakerMedia
import Testing

@Test func deckKeepsOpacityAndTextInsetsWhenEditingAndScaling() throws {
    let box = SlideElement(kind: .rectangle, x: 5, y: 10, width: 120, height: 55, text: "Lake",
                           fill: 0x014468, fillOpacity: 0.45,
                           textInsets: .init(left: 10, top: 0.5, right: 2, bottom: 6))
    let deck = Deck(width: 160, height: 90, slides: [Slide(elements: [box])])
    let source = try deck.swiftSource()
    #expect(try Deck(swiftSource: source) == deck)
    let starter = try Deck.starter.swiftSource()
    #expect(!starter.contains("fillOpacity:") && !starter.contains("textInsets:"))
    let result = try Deck(width: 320, height: 180).applying(.insertSlides(deck), at: .init())
    let scaled = try #require(result.deck.slides.last?.elements.first)
    #expect(scaled.textInsets == .init(left: 20, top: 1, right: 4, bottom: 12))
    #expect(scaled.fillOpacity == 0.45)
    for invalid in ["left: -1", "left: 0, left: 5", "left: 65537", "right: 3, top: 2"] {
        let modified = source.replacingOccurrences(of: "left: 10, top: 0.5, right: 2, bottom: 6", with: invalid)
        #expect(throws: (any Error).self) { try Deck(swiftSource: modified) }
    }
    for opacity in [-0.1, 1.01, .infinity, .nan] {
        var invalid = deck
        invalid.slides[0].elements[0].fillOpacity = opacity
        #expect(throws: DeckFailure.color) { try invalid.validate() }
    }
}

@Test func deckTextAlignsAndWrapsInsideThePaintedFrame() throws {
    var box = SlideElement(kind: .rectangle, x: 0, y: 0, width: 120, height: 80, rotation: 30,
                           text: "Tiny", fontSize: 10, alignment: .right, verticalAlignment: .bottom,
                           fill: 0x44AAAA, textInsets: .init(left: 20, top: 10, right: 30, bottom: 25))
    let span = try #require(OfficeTextLayout(box).spans.first)
    #expect(abs(span.x + span.width - 90) < 0.01)
    #expect(abs(span.y + span.height - 55) < 0.01)
    box.alignment = .left
    box.verticalAlignment = .top
    box.text = "Small words on two lines"
    let text = OfficeTextLayout(box)
    #expect(text.spans.first?.x == 20)
    #expect(abs((text.spans.first?.y ?? 0) - 10) < 0.01)
    #expect(text.spans.count == 2)
    box.width = 50
    let narrow = OfficeTextLayout(box)
    #expect(narrow.clipped && narrow.spans.isEmpty)
}

@Test func deckPDFClipsInsetTextAndRestoresOpaqueLabelsAndBorders() throws {
    var item = SlideElement(kind: .rectangle, x: 5, y: 5, width: 220, height: 80,
                            text: "Water", fontSize: 14, fill: 0xFF0000, stroke: 0x102030,
                            fillOpacity: 0.4, textInsets: .init(left: 22, top: 9, right: 8, bottom: 7))
    let deck = Deck(slides: [Slide(elements: [item, item]), Slide(elements: [item])])
    let pdf = String(decoding: try deck.pdf(), as: UTF8.self)
    #expect(pdf.components(separatedBy: "/A40000 << /Type /ExtGState /ca 0.4 >>").count == 3)
    #expect(pdf.components(separatedBy: "q /A40000 gs ").count == 4)
    #expect(!pdf.contains("/CA "))
    #expect(pdf.contains("re B\nQ\nq 22 9 190 64 re W n"))
    item.textInsets.top = 75
    let hidden = Deck(slides: [Slide(elements: [item])])
    #expect(hidden.pdfWarnings.contains { $0.contains("clipped") })
    #expect(!String(decoding: try hidden.pdf(), as: UTF8.self).contains(" BT\n"))
}
