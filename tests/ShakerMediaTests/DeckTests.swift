import Foundation
import ShakerMedia
import Testing

@Test func deckSourceIsReadableSwiftAndRetainsEveryProperty() throws {
    let tricky = "élève\t👋\n\\(one) \"Two\" \\ \r\nA\u{2028}B\u{85}C"
    let elements = [
        SlideElement(kind: .text, x: -16.5, y: 25, width: 800, height: 250, rotation: -27.25,
                     text: tricky, fontSize: 17.5, bold: true, italic: true, alignment: .center, verticalAlignment: .bottom,
                     color: 0x000000, fill: 0xFFFE01, stroke: 0x030405, strokeWidth: 1.75),
        SlideElement(kind: .line, x: 10, y: 80, width: 0, height: 270, color: 0x003401),
    ]
    var deck = Deck.starter
    deck.slides.append(Slide(background: 0x0000BB, elements: elements, notes: tricky))
    let source = try deck.swiftSource()
    #expect(source.contains(#"#Editor("Deck")"#))
    #expect(source.contains("Slide(background: 0x0000BB"))
    #expect(source.contains("SlideElement(kind: .text, x: -16.5"))
    #expect(source.contains(#"text: "Blue hour""#))
    #expect(!source.contains("base64"))
    let restored = try Deck(swiftSource: source)
    #expect(restored == deck)
    #expect(try restored.swiftSource().utf8.elementsEqual(source.utf8))
    let document = try MediaDocument(swiftSource: source) { _ in throw MediaFailure.missingResource }
    #expect(document.resourcePaths.isEmpty && document.resourcePath == nil)
    #expect(document == .deck(deck))
    #expect(try document.swiftSource() == source)
}

@Test func deckLiteralGrammarProtectsUnrelatedSwift() throws {
    let source = try Deck.starter.swiftSource()
    let values = [source + "print(1)", source + "// retain this too",
                  source.replacingOccurrences(of: "Blue hour", with: #"\(calculation())"#),
                  source.replacingOccurrences(of: "fontSize: 80", with: "bold: true, fontSize: 80"),
                  source.replacingOccurrences(of: "width: 960", with: "width: Double(side)"),
                  source.replacingOccurrences(of: "0xFFAE73", with: "0xFFFFFFFF"),
                  source.replacingOccurrences(of: "0xFFAE73", with: "0xG0"),
                  source.replacingOccurrences(of: "width: 960", with: "width: 1e999")]
    for invalid in values {
        #expect(throws: (any Error).self) { try Deck(swiftSource: invalid) }
    }
    let concise = """
    import ShakerEditor
    import ShakerMedia
    #Editor("Deck") { Deck(slides: [Slide(), Slide(background: 0), Slide(notes: "Notes")]) }
    """
    #expect(try Deck(swiftSource: concise).slides == [Slide(), Slide(background: 0), Slide(notes: "Notes")])
}

@Test func deckShapesPicturesAndLayoutsUseBoundedDimensions() throws {
    let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+Xb3UAAAAASUVORK5CYII="))
    var slide = Slide(elements: [SlideElement(kind: .image, x: 16, y: 20, width: 10, height: 10, image: png)])
    let deck = Deck(width: 720, height: 540, slides: [slide])
    #expect(try Deck(swiftSource: deck.swiftSource()).slides.first?.elements.first?.image == png)
    for layout in Deck.Layout.allCases {
        let next = Deck(width: deck.width, height: deck.height, slides: [deck.slide(layout: layout)])
        #expect(try Deck(swiftSource: next.swiftSource()) == next)
        for shape in next.slides[0].elements {
            #expect(shape.x >= 0 && shape.y >= 0 && shape.x + shape.width <= next.width && shape.y + shape.height <= next.height)
        }
    }
    for end in 0..<24 {
        #expect(throws: DeckFailure.image) { try SlideElement.imageSize(png.prefix(end)) }
    }
    var huge = png
    huge[16] = 255
    #expect(throws: DeckFailure.image) { try SlideElement.imageSize(huge) }
    slide.elements[0].image = nil
    #expect(throws: DeckFailure.image) { try Deck(slides: [slide]).validate() }
    #expect(throws: DeckFailure.slideCount) { try Deck(slides: []).validate() }
    #expect(throws: DeckFailure.size) { try Deck(width: .nan).swiftSource() }
    #expect(throws: DeckFailure.text) { try Deck(slides: [.init(notes: "no\u{0}end")]).validate() }
    #expect(throws: DeckFailure.elements) { try Deck(slides: [Slide(elements: Array(repeating: slide.elements[0], count: Deck.elementLimit + 1))]).validate() }
}

@Test func deckHitTestingAndRotationKeepTheFixedResizeCorner() {
    let item = SlideElement(kind: .rectangle, x: 100, y: 160, width: 120, height: 80, rotation: 33)
    let anchor = item.point(u: 0, v: 0)
    let end = item.point(u: 1, v: 1)
    let moved = item.resized(dx: 24, dy: 34)
    let fixed = moved.point(u: 0, v: 0)
    let handle = moved.point(u: 1, v: 1)
    #expect(hypot(anchor.x - fixed.x, anchor.y - fixed.y) < 0.001)
    #expect(hypot(handle.x - end.x - 24, handle.y - end.y - 34) < 0.001)
    #expect(item.contains(x: 160, y: 200))
    #expect(!item.contains(x: 100, y: 160))
    let ellipse = SlideElement(kind: .ellipse, x: 0, y: 0, width: 80, height: 80)
    #expect(!ellipse.contains(x: 2, y: 2))
    #expect(ellipse.contains(x: 20, y: 20))
    let line = SlideElement(kind: .line, x: 2, y: 4, width: 100, height: 0)
    #expect(!line.contains(x: 50, y: 6))
    #expect(line.contains(x: 50, y: 6, tolerance: 3))
    #expect(!line.contains(x: 129, y: 4, tolerance: 3))
}
