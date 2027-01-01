import Foundation
@_spi(Office) import ShakerMedia
import Testing

private let hyperlink = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink"

@Test func powerpointTextLinksAreEditableAndLocalToEachSlide() throws {
    let first = "https://example.invalid/notes?a=1&b=2#field"
    let second = "http://example.invalid/map"
    let pages = [first, second].map { address in
        Slide(elements: [.init(kind: .text, x: 15, y: 20, width: 450, height: 250, color: 0x303030,
                               runs: [TextRun("Read", link: address), TextRun(" the "),
                                      TextRun("map", bold: true, underline: false, color: 0x303030,
                                              highlight: 0xFFDD77, link: second)])], notes: "Notes")
    }
    let deck = Deck(slides: pages)
    let data = try deck.pptx()
    let parts = try OfficeArchive.read(data)
    let rels = String(decoding: try #require(parts["ppt/slides/_rels/slide1.xml.rels"]), as: UTF8.self)
    #expect(rels.contains("Type=\"\(hyperlink)\""))
    #expect(rels.contains("Target=\"https://example.invalid/notes?a=1&amp;b=2#field\" TargetMode=\"External\""))
    let imported = try Deck.importingPowerPoint(data)
    #expect(imported.warnings.isEmpty)
    #expect(imported.deck == deck)
    #expect(try Deck(swiftSource: imported.deck.swiftSource()) == deck)
    var invalid = deck
    invalid.slides[0].elements[0].runs[0].link = "file:///notes"
    #expect(throws: DeckFailure.text) { try invalid.pptx() }
}

@Test func powerpointRequiresAnExplicitPassiveRelationshipForTextLinks() throws {
    var parts = try OfficeArchive.read(Deck().pptx())
    let address = "https://example.invalid/map"
    let destinations = [address, "file:///notes", "javascript:void(0)", "//example.invalid", "#slide1",
                        "https://user@example.invalid/", "https://example.invalid/has space"]
    var relationships = ""
    var runs = ""
    for (id, url) in destinations.enumerated() {
        relationships += """
            <Relationship Id="u\(id)" Type="\(hyperlink)" Target="\(OfficeXML.escape(url))" TargetMode="External"/>
            """
        runs += #"<r><rPr><hlinkClick r:id="u\#(id)"/></rPr><t>\#(id)</t></r>"#
    }
    parts["ppt/slides/_rels/slide1.xml.rels"] = Data("""
        <Relationships>\(relationships)
        <Relationship Id="other" Type="urn:other/hyperlink" Target="\(address)" TargetMode="External"/>
        <Relationship Id="internal" Type="\(hyperlink)" Target="\(address)"/>
        <Relationship Id="image" Type="image" Target="\(address)" TargetMode="External"/>
        </Relationships>
        """.utf8)
    parts["ppt/slides/slide1.xml"] = Data("""
        <sld><cSld><spTree><sp><nvSpPr><cNvPr><hlinkClick r:id="u0"/></cNvPr></nvSpPr>
        <spPr><xfrm><off x="0" y="0"/><ext cx="5080000" cy="1270000"/></xfrm></spPr>
        <txBody><p><pPr><defRPr><hlinkClick r:id="u0"/></defRPr></pPr>\(runs)
          <r><rPr><hlinkClick r:id="other"/></rPr><t>A</t></r>
          <r><rPr><hlinkClick r:id="internal"/></rPr><t>B</t></r>
          <r><rPr><hlinkClick r:id="image"/></rPr><t>C</t></r>
          <r><rPr><hlinkClick r:id="u0" action="ppaction://hlinksldjump"/></rPr><t>D</t></r>
          <r><rPr><hlinkClick r:id="u0"><snd/></hlinkClick></rPr><t>E</t></r>
          <r><rPr><hlinkMouseOver r:id="u0"/></rPr><t>F</t></r>
          <r><rPr><hlinkClick r:id="missing"/></rPr><t>G</t></r>
          <r><rPr><hlinkClick/></rPr><t>H</t></r>
        </p></txBody></sp></spTree></cSld></sld>
        """.utf8)
    let result = try Deck.importingPowerPoint(OfficeArchive.write(parts))
    let box = try #require(result.deck.slides.first?.elements.first)
    #expect(box.runs == [TextRun("0", link: address), TextRun("123456ABCDEFGH")])
    #expect(result.warnings.contains { $0.contains("External") })
    #expect(result.warnings.contains { $0.contains("text links and actions") })
    #expect(result.warnings.contains { $0.contains("slide objects") })
    #expect(result.warnings.contains { $0.contains("Pointer actions") })
}

@Test func powerpointJumpsTrackTheTargetThroughSlideEditsAndRoundTrips() throws {
    let mail = "mailto:hello@example.org?subject=New%20note"
    var words = try #require(SlideElement.Words("Next", in: .init(
        kind: .text, x: 12, y: 14, width: 200, height: 30,
        runs: [TextRun("Next"), TextRun(" or ", italic: true), TextRun("mail", link: mail)])))
    words.link = "#slide:2"
    let deck = Deck(slides: [Slide(elements: [words.element]), Slide(notes: "Second")])
    let data = try deck.pptx()
    let parts = try OfficeArchive.read(data)
    let slide = String(decoding: try #require(parts["ppt/slides/slide1.xml"]), as: UTF8.self)
    #expect(slide.contains("ppaction://hlinksldjump"))
    let imported = try Deck.importingPowerPoint(data)
    #expect(imported.deck == deck)
    #expect(imported.warnings.isEmpty)
    #expect(try Deck(swiftSource: deck.swiftSource()) == deck)
    let moved = try deck.applying(.moveSlide(to: 0), at: .init(slide: 1)).deck
    #expect(moved.slides[1].elements[0].runs.first?.link == "#slide:1")
    let inserted = try deck.applying(.insertSlides(deck), at: .init()).deck
    #expect(inserted.slides[0].elements[0].runs.first?.link == "#slide:4")
    #expect(inserted.slides[1].elements[0].runs.first?.link == "#slide:3")
    let removed = try deck.applying(.deleteSlide, at: .init(slide: 1)).deck
    #expect(removed.slides[0].elements[0].runs.first?.link == nil)
    #expect(removed.slides[0].elements[0].runs.last?.link == mail)
    #expect(removed.warnings.contains { $0.contains("deleted slide") })

    for target in ["#slide:2", "mailto:hello@example.org?bcc=reader@example.org"] {
        var unsafe = parts
        let rels = "ppt/slides/_rels/slide1.xml.rels"
        let xml = String(decoding: try #require(parts[rels]), as: UTF8.self)
        unsafe[rels] = Data(xml.replacingOccurrences(of: mail, with: target).utf8)
        let result = try Deck.importingPowerPoint(OfficeArchive.write(unsafe))
        #expect(result.deck.slides[0].elements[0].runs.last?.link == nil)
        #expect(result.warnings.contains { $0.contains("External") })
    }
}
