import Foundation
@_spi(Office) import ShakerMedia
import Testing

@Test func powerpointOrientsNestedGroupsAboutTheirOwnCenters() throws {
    var parts = try OfficeArchive.read(Deck().pptx())
    // The outer group maps a 150 × 90 child frame to a 300 × 180 box
    // at (100, 50), then rotates 90° around (250, 140). The inner group
    // turns back through 90° around its own center, leaving upright text.
    parts["ppt/slides/slide1.xml"] = Data("""
        <sld><cSld><spTree><grpSp>
        <grpSpPr><xfrm rot="5400000">
          <off x="1270000" y="635000"/><ext cx="3810000" cy="2286000"/>
          <chOff x="127000" y="254000"/><chExt cx="1905000" cy="1143000"/>
        </xfrm></grpSpPr>
        <sp><spPr><xfrm rot="600000">
          <off x="254000" y="444500"/><ext cx="254000" cy="127000"/>
        </xfrm><prstGeom prst="ellipse"/></spPr></sp>
        <grpSp><grpSpPr><xfrm rot="-5400000">
          <off x="635000" y="635000"/><ext cx="381000" cy="254000"/>
          <chOff x="0" y="0"/><chExt cx="381000" cy="254000"/>
        </xfrm></grpSpPr>
        <sp><spPr><xfrm><off x="0" y="0"/><ext cx="127000" cy="127000"/></xfrm></spPr>
        <txBody><bodyPr lIns="12700" tIns="25400"/><p><r><t>A</t></r></p></txBody></sp>
        </grpSp></grpSp></spTree></cSld></sld>
        """.utf8)
    let result = try Deck.importingPowerPoint(OfficeArchive.write(parts))
    let items = try #require(result.deck.slides.first?.elements)
    try #require(items.count == 2)
    #expect(items[0].kind == .ellipse)
    #expect(items[0].x == 280 && items[0].y == 20)
    #expect(items[0].width == 40 && items[0].height == 20)
    #expect(items[0].rotation == 100)
    #expect(items[1].text == "A")
    #expect(items[1].x == 230 && items[1].y == 80)
    #expect(items[1].rotation == 0)
    #expect(items[1].textInsets == .init(left: 2, top: 4))
    #expect(try Deck.importingPowerPoint(result.deck.pptx()).deck.slides == result.deck.slides)
}

@Test func powerpointKeepsExplicitTextInsetsInSlideCoordinates() throws {
    var parts = try OfficeArchive.read(Deck().pptx())
    let marker = #"<nvSpPr><nvPr><ph type="title" idx="1"/></nvPr></nvSpPr>"#
    let frame = #"<xfrm rot="5400000"><off x="1270000" y="2540000"/><ext cx="5080000" cy="2540000"/></xfrm>"#
    parts["ppt/slideLayouts/slideLayout1.xml"] = Data("""
        <sldLayout><cSld><spTree><sp>\(marker)<spPr>\(frame)</spPr>
          <txBody><bodyPr lIns="508000" rIns="127000" tIns="254000" bIns="127000"/></txBody>
        </sp></spTree></cSld></sldLayout>
        """.utf8)
    parts["ppt/slides/slide1.xml"] = Data("""
        <sld><cSld><spTree>
          <sp>\(marker)<spPr/><txBody><bodyPr lIns="381000"/><p><r><t>Title</t></r></p></txBody></sp>
          <sp><spPr>\(frame)<prstGeom prst="rect"/><solidFill><srgbClr val="113355"/></solidFill></spPr>
          <txBody><bodyPr lIns="381000"/><p><r><t>Label</t></r></p></txBody></sp>
        </spTree></cSld></sld>
        """.utf8)
    let result = try Deck.importingPowerPoint(OfficeArchive.write(parts))
    let items = try #require(result.deck.slides.first?.elements)
    try #require(items.count == 2)
    // Both frames stay editable at the original position. The 30 pt local
    // override replaces just the inherited 40 pt left margin.
    #expect(items[0].rotation == 90)
    #expect(items[0].x == 100 && items[0].y == 200)
    #expect(items[0].textInsets == .init(left: 30, top: 20, right: 10, bottom: 10))
    #expect(items[0].textWidth == 360 && items[0].textHeight == 170)
    #expect(items[1].x == 100 && items[1].width == 400)
    #expect(items[1].textInsets == .init(left: 30))
    #expect(!result.warnings.contains { $0.contains("text margins") })
    #expect(try Deck.importingPowerPoint(result.deck.pptx()).deck.slides == result.deck.slides)
}

@Test func powerpointSolidFillsKeepOpacityWithoutChangingTheRGBOrText() throws {
    let elements = [0, 0.45, 0.99999, 1].map { opacity in
        SlideElement(kind: .rectangle, x: 12, y: 20, width: 300, height: 85, text: "Water",
                     color: 0xFFFFFF, fill: 0x0D84A1, stroke: 0x100005, fillOpacity: opacity,
                     textInsets: .init(left: 32.4, top: 4, right: 16, bottom: 8.5))
    }
    let deck = Deck(slides: [Slide(elements: elements)])
    let data = try deck.pptx()
    let parts = try OfficeArchive.read(data)
    let xml = String(decoding: try #require(parts["ppt/slides/slide1.xml"]), as: UTF8.self)
    #expect(xml.contains(#"<a:srgbClr val="0D84A1"><a:alpha val="45000"/>"#))
    #expect(xml.contains(#"lIns="411480" tIns="50800" rIns="203200" bIns="107950""#))
    let exported = try Deck.importingPowerPoint(data)
    #expect(exported.warnings.isEmpty)
    #expect(exported.deck.slides == deck.slides)
}

@Test func powerpointResolvesInheritedFillOpacityAndWarnsForUnsupportedEffects() throws {
    var parts = try OfficeArchive.read(Deck().pptx())
    let marker = #"<nvSpPr><nvPr><ph type="body" idx="2"/></nvPr></nvSpPr>"#
    let frame = #"<xfrm><off x="0" y="0"/><ext cx="2540000" cy="762000"/></xfrm>"#
    parts["ppt/slideLayouts/slideLayout1.xml"] = Data("""
        <sldLayout><cSld><spTree><sp>\(marker)<spPr>\(frame)
          <solidFill><srgbClr val="121314"><alpha val="60%"/><alphaMod val="50000"/>
            <alphaOff val="10000"/></srgbClr></solidFill>
        </spPr></sp></spTree></cSld></sldLayout>
        """.utf8)
    parts["ppt/slides/slide1.xml"] = Data("""
        <sld><cSld><spTree>
          <sp>\(marker)<spPr/></sp>
          <sp>\(marker)<spPr><noFill/></spPr></sp>
          <sp><spPr>\(frame)<ln><solidFill><srgbClr val="213243"><alpha val="50000"/></srgbClr></solidFill></ln></spPr>
            <txBody><bodyPr lIns="-12700" tIns="762000"/><p><r><t>Notes</t></r></p></txBody></sp>
        </spTree></cSld></sld>
        """.utf8)
    let result = try Deck.importingPowerPoint(OfficeArchive.write(parts))
    let items = try #require(result.deck.slides.first?.elements)
    try #require(items.count == 3)
    #expect(items[0].fill == 0x121314 && items[0].fillOpacity == 0.4)
    #expect(items[1].fill == nil && items[1].fillOpacity == 1)
    #expect(items[2].textInsets == .init(top: 60))
    #expect(result.warnings.contains { $0.contains("Transparency") })
    #expect(result.warnings.contains { $0.contains("invalid text margins") })
    #expect(result.warnings.contains { $0.contains("no space") })
}
