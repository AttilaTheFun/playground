import Foundation
@_spi(Office) import ShakerMedia
import Testing

@Test func powerpointStarterPreservesEveryEditableObject() throws {
    let original = Deck.starter
    let data = try original.pptx()
    let imported = try Deck.importingPowerPoint(data)
    #expect(imported.warnings.isEmpty)
    #expect(imported.deck == original)
    let parts = try OfficeArchive.read(data)
    for name in ["ppt/theme/theme1.xml", "ppt/slideMasters/slideMaster1.xml", "ppt/slideLayouts/slideLayout1.xml",
                 "ppt/notesMasters/notesMaster1.xml", "ppt/notesSlides/notesSlide1.xml"] {
        #expect(parts[name] != nil)
    }
    for (name, bytes) in parts where name.hasSuffix(".rels") {
        let source = name == "_rels/.rels" ? "" : String(name.dropLast(5)).replacingOccurrences(of: "/_rels/", with: "/")
        for node in try OfficeXML.parse(bytes).children {
            let target = try #require(node.attributes["Target"])
            let path = try OfficeArchive.resolve(target, relativeTo: source)
            #expect(parts[path] != nil)
        }
    }
}

private func presentationPictures() throws -> (Data, Data) {
    // Two original solid-color 2×2 images in different formats.
    let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR42mM8reDDwMDAxMDAwMDAAAAPPQE74DX0iAAAAABJRU5ErkJggg=="))
    let jpeg = try #require(Data(base64Encoded: """
        /9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDA\
        xNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMj\
        IyMjIyMjIyMjL/wAARCAACAAIDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAb/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/\
        8QAFQEBAQAAAAAAAAAAAAAAAAAAAwf/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCXACpL/9k=
        """))
    return (png, jpeg)
}

@Test func powerpointStyledShapesNotesAndPictures() throws {
    let (png, jpeg) = try presentationPictures()
    let photo = SlideElement(kind: .image, x: 10, y: 22, width: 90, height: 90, rotation: 30, image: png)
    let deck = Deck(width: 842, height: 595, slides: [
        Slide(background: 0x001234, elements: [
            .init(kind: .text, x: -22.75, y: 12, width: 620, height: 220, rotation: -12.25,
                  text: " A & B <3\n\ncafé 🎶\t東京 ", fontSize: 32.5, bold: true, italic: true,
                  alignment: .right, color: 0xFFEEDD),
            .init(kind: .line, x: 30, y: 275, width: 500, height: 0, stroke: 0x120055, strokeWidth: 2.5),
            .init(kind: .ellipse, x: 32, y: 302, width: 100, height: 88, text: "Yes",
                  alignment: .center, fill: 0xABCDEF, stroke: 0),
            .init(kind: .rectangle, x: 230, y: 302, width: 80, height: 50, text: "Box"),
            photo,
        ], notes: "First & last\n\nSay <hello>.\n"),
        Slide(elements: [photo, .init(kind: .image, x: 60, y: 40, width: 110, height: 76, image: jpeg)]),
    ])
    let bytes = try deck.pptx()
    let parts = try OfficeArchive.read(bytes)
    #expect(parts.keys.filter { $0.hasPrefix("ppt/media/") }.count == 2)
    let imported = try Deck.importingPowerPoint(bytes)
    #expect(imported.warnings.isEmpty)
    #expect(imported.deck == deck)
}

@Test func powerpointFollowsReferencesAndInheritsPlaceholderDefaults() throws {
    var parts = try OfficeArchive.read(Deck(slides: [Slide(background: 123), Slide()]).pptx())
    // A presentation can list slide 2 first. Its title inherits its position
    // from the layout, its font size from the master and its color from the theme.
    let ns = """
        xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" \
        xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" \
        xmlns:q="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        """
    let ph = #"<p:nvSpPr><p:nvPr><p:ph type="title" idx="5"/></p:nvPr></p:nvSpPr>"#
    parts["ppt/presentation.xml"] = Data("""
        <p:presentation \(ns)><p:sldIdLst><p:sldId id="257" q:id="rId4"/><p:sldId id="256" q:id="rId3"/></p:sldIdLst>
        <p:sldSz cx="9144000" cy="6858000"/></p:presentation>
        """.utf8)
    parts["ppt/slides/slide2.xml"] = Data("""
        <p:sld \(ns)><p:cSld><p:spTree><p:sp>\(ph)<p:spPr/>
        <p:txBody><a:p><a:r><a:t>Title</a:t></a:r></a:p></p:txBody>
        </p:sp></p:spTree></p:cSld></p:sld>
        """.utf8)
    parts["ppt/slideLayouts/slideLayout1.xml"] = Data("""
        <p:sldLayout \(ns)><p:cSld><p:spTree><p:sp>\(ph)
        <p:spPr><a:xfrm><a:off x="127000" y="254000"/><a:ext cx="5080000" cy="1270000"/></a:xfrm></p:spPr>
        <p:txBody><a:bodyPr anchor="ctr"/></p:txBody>
        </p:sp></p:spTree></p:cSld></p:sldLayout>
        """.utf8)
    parts["ppt/slideMasters/slideMaster1.xml"] = Data("""
        <p:sldMaster \(ns)><p:txStyles><p:titleStyle><a:lvl1pPr algn="ctr">
        <a:defRPr sz="4800" b="1"><a:solidFill><a:schemeClr val="accent1"/></a:solidFill></a:defRPr>
        </a:lvl1pPr></p:titleStyle></p:txStyles></p:sldMaster>
        """.utf8)
    let result = try Deck.importingPowerPoint(OfficeArchive.write(parts))
    #expect(result.deck.width == 720)
    #expect(result.deck.slides.last?.background == 123)
    #expect(result.deck.slides.first?.elements == [
        SlideElement(kind: .text, x: 10, y: 20, width: 400, height: 100,
                     text: "Title", fontSize: 48, bold: true, alignment: .center, verticalAlignment: .center, color: 0x336CCB)
    ])
}

@Test func powerpointKeepsVerticalAnchorsIndependentOfShapeAndHorizontalAlignment() throws {
    var slide = Slide()
    for (i, alignment) in SlideElement.VerticalAlignment.allCases.enumerated() {
        for (j, kind) in [SlideElement.Kind.text, .rectangle, .ellipse].enumerated() {
            slide.elements.append(.init(kind: kind, x: 300 * Double(i), y: 150 * Double(j),
                width: 260, height: 135, text: "Position", alignment: .right, verticalAlignment: alignment))
        }
    }
    let deck = Deck(slides: [slide])
    let result = try Deck.importingPowerPoint(deck.pptx())
    #expect(result.warnings.isEmpty)
    #expect(result.deck == deck)
}

@Test func powerpointListMarkersObeyParagraphAndMasterStyles() throws {
    var parts = try OfficeArchive.read(Deck().pptx())
    // An untyped content placeholder takes list styling from the master's body style.
    parts["ppt/slideMasters/slideMaster1.xml"] = Data("""
        <sldMaster><txStyles><bodyStyle>
          <lvl1pPr algn="r"><buAutoNum type="arabicPeriod" startAt="3"/><defRPr sz="3000"/></lvl1pPr>
          <lvl2pPr><buChar char="–"/></lvl2pPr>
        </bodyStyle></txStyles></sldMaster>
        """.utf8)
    parts["ppt/slides/slide1.xml"] = Data("""
        <sld><cSld><spTree><sp><nvSpPr><nvPr><ph idx="1"/></nvPr></nvSpPr>
        <spPr><xfrm><off x="0" y="0"/><ext cx="6350000" cy="6350000"/></xfrm></spPr>
        <txBody><bodyPr anchor="b"><normAutofit fontScale="80000"/></bodyPr>
        <p><r><rPr sz="500"/><t/></r><r><t>Start</t></r></p>
        <p><pPr lvl="1"/><r><t>Nested</t></r><br/><r><t>continued</t></r></p>
        <p><r><t>Finish</t></r></p>
        <p><pPr><buNone/></pPr><r><t>Plain</t></r></p>
        <p><pPr><buAutoNum type="alphaUcParenR" startAt="2"/></pPr><r><t>Appendix</t></r></p>
        <p><pPr><buChar char="invalid"/></pPr><r><t>End</t></r></p>
        </txBody></sp></spTree></cSld></sld>
        """.utf8)
    let read = try Deck.importingPowerPoint(OfficeArchive.write(parts))
    let box = try #require(read.deck.slides.first?.elements.first)
    #expect(box.text == "3. Start\n    – Nested\ncontinued\n4. Finish\nPlain\nB) Appendix\n• End")
    #expect(box.fontSize == 24)
    #expect(box.alignment == .right)
    #expect(box.verticalAlignment == .bottom)
    #expect(read.warnings.contains { $0.contains("List markers") })
    let again = try Deck.importingPowerPoint(read.deck.pptx())
    #expect(again.deck.slides == read.deck.slides)
    #expect(again.warnings.isEmpty)
}

@Test func powerpointReportsUnsupportedContentWithoutOpeningExternalLinks() throws {
    var parts = try OfficeArchive.read(Deck().pptx())
    let rels = "ppt/slides/_rels/slide1.xml.rels"
    parts[rels] = Data("""
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="external" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image"
          Target="https://example.invalid/picture.jpg" TargetMode="External"/>
        </Relationships>
        """.utf8)
    parts["ppt/slides/slide1.xml"] = Data("""
        <sld><cSld><spTree><graphicFrame/><sp>
        <spPr><xfrm><off x="0" y="0"/><ext cx="1270000" cy="1270000"/></xfrm></spPr>
        <txBody><p><r><rPr b="1"><latin typeface="Courier New"/></rPr><t>Still</t></r><br/><r><t>here</t></r></p></txBody>
        </sp></spTree></cSld><transition/></sld>
        """.utf8)
    let result = try Deck.importingPowerPoint(OfficeArchive.write(parts))
    #expect(result.deck.slides.first?.elements.first?.text == "Still\nhere")
    #expect(result.warnings.contains { $0.contains("External") })
    #expect(result.warnings.contains { $0.contains("Charts") })
    #expect(result.deck.warnings == result.warnings)
    let runs = try #require(result.deck.slides.first?.elements.first?.runs)
    #expect(runs == [TextRun("Still\n", font: "Courier New"), TextRun("here", bold: false)])
    #expect(result.warnings.contains { $0.contains("transitions") })
}

@Test func powerpointRichTextPreservesExplicitStyleChangesAndHighlights() throws {
    let item = SlideElement(kind: .text, x: 12, y: 32, width: 853, height: 190, fontSize: 40,
        bold: true, font: "Aptos", underline: true, strike: true, runs: [
            TextRun("Before "),
            TextRun("NOW", font: "Book & Sans", size: 46.5, bold: false, italic: true, underline: false,
                    strike: false, color: 0x4F48AB, highlight: 0xFFF98C),
            TextRun(" after\nEnd.")
        ])
    let original = Deck(slides: [Slide(elements: [item])])
    let bytes = try original.pptx()
    let xml = try #require(try OfficeArchive.read(bytes)["ppt/slides/slide1.xml"])
    let source = String(decoding: xml, as: UTF8.self)
    #expect(source.contains(#"<a:highlight><a:srgbClr val="FFF98C"/></a:highlight>"#))
    #expect(source.contains("Book &amp; Sans"))
    let read = try Deck.importingPowerPoint(bytes)
    #expect(read.deck == original)
    #expect(read.warnings.isEmpty)
}

@Test func powerpointRejectsBrokenPackagesAndInvalidOutput() throws {
    var parts = try OfficeArchive.read(Deck().pptx())
    parts["ppt/slides/slide1.xml"] = nil
    #expect(throws: (any Error).self) { try Deck.importingPowerPoint(OfficeArchive.write(parts)) }
    #expect(throws: (any Error).self) { try Deck.importingPowerPoint(Data()) }
    #expect(throws: (any Error).self) { try Deck(width: 24).pptx() }
    let manyLines = Slide(notes: String(repeating: "\n", count: 8193))
    #expect(throws: (any Error).self) { try Deck(slides: [manyLines]).pptx() }
    #expect(throws: DeckFailure.size) { try Deck(height: .infinity).pptx() }
}

@Test func powerpointSharedLayoutRetainsIndependentSlideColorsAndNotesBudget() throws {
    let sample = Deck(slides: [Slide(notes: "One"), Slide(notes: "Two")])
    var parts = try OfficeArchive.read(sample.pptx())
    for n in 1...2 {
        let mapping = n == 1 ? #"<clrMapOvr><overrideClrMapping bg1="accent1"/></clrMapOvr>"# : ""
        parts["ppt/slides/slide\(n).xml"] = Data("""
            <sld><cSld><bg><bgPr><solidFill><schemeClr val="bg1"/></solidFill></bgPr></bg>
            <spTree/></cSld>\(mapping)</sld>
            """.utf8)
    }
    let links = "ppt/slides/_rels/"
    parts[links + "slide2.xml.rels"] = parts[links + "slide1.xml.rels"]
    let result = try Deck.importingPowerPoint(OfficeArchive.write(parts))
    #expect(result.deck.slides == [Slide(background: 0x336CCB, notes: "One"), Slide(notes: "One")])

    // One notes part referenced twice still produces twice as much text.
    let text = String(repeating: "a", count: Deck.textLimit / 2 + 1)
    parts["ppt/notesSlides/notesSlide1.xml"] = Data("""
        <notes><cSld><spTree><sp><txBody><p><r><t>\(text)</t></r></p></txBody></sp></spTree></cSld></notes>
        """.utf8)
    #expect(throws: DeckFailure.text) { try Deck.importingPowerPoint(OfficeArchive.write(parts)) }
}

@Test func powerpointCountsInsertedListMarkersAgainstTextLimit() throws {
    var parts = try OfficeArchive.read(Deck().pptx())
    let text = String(repeating: "A", count: Deck.textLimit - 1)
    parts["ppt/slides/slide1.xml"] = Data("""
        <sld><cSld><spTree><sp>
        <spPr><xfrm><off x="0" y="0"/><ext cx="1270000" cy="1270000"/></xfrm></spPr>
        <txBody><p><pPr lvl="99"><buAutoNum type="arabicPeriod" startAt="9223372036854775807"/></pPr>
        <r><t>\(text)</t></r></p></txBody></sp></spTree></cSld></sld>
        """.utf8)
    #expect(throws: DeckFailure.text) { try Deck.importingPowerPoint(OfficeArchive.write(parts)) }
}

@Test func powerpointBackgroundLogoAndLayoutUseTheirOwnRelationships() throws {
    let (png, jpeg) = try presentationPictures()
    var parts = try OfficeArchive.read(Deck(slides: Array(repeating: Slide(), count: 4)).pptx())
    let transform = #"<spPr><xfrm><off x="12700" y="25400"/><ext cx="762000" cy="508000"/></xfrm></spPr>"#
    func title(_ text: String) -> String {
        "<sp>\(transform)<txBody><p><r><t>\(text)</t></r></p></txBody></sp>"
    }
    let image = #"<blipFill><blip r:embed="badge"/></blipFill>"#
    let path = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    let ns = "xmlns:r=\"\(path)\""
    parts["ppt/media/photo.png"] = png
    parts["ppt/media/logo.jpg"] = jpeg
    parts["ppt/theme/theme1.xml"] = Data("""
        <theme \(ns)><themeElements><fmtScheme><bgFillStyleLst>\(image)</bgFillStyleLst>
        </fmtScheme></themeElements></theme>
        """.utf8)
    parts["ppt/theme/_rels/theme1.xml.rels"] = Data("""
        <Relationships><Relationship Id="badge" Type="\(path)/image" Target="../media/photo.png"/></Relationships>
        """.utf8)
    parts["ppt/slideMasters/slideMaster1.xml"] = Data("""
        <sldMaster \(ns)><cSld><bg><bgRef idx="1001"/></bg><spTree>
        <pic>\(image)\(transform)</pic>
        <sp><nvSpPr><nvPr><ph type="title"/></nvPr></nvSpPr>\(transform)
        <txBody><p><r><t>Master sample</t></r></p></txBody></sp></spTree></cSld></sldMaster>
        """.utf8)
    parts["ppt/slideMasters/_rels/slideMaster1.xml.rels"] = Data("""
        <Relationships><Relationship Id="badge" Type="\(path)/image" Target="../media/logo.jpg"/>
        <Relationship Id="theme" Type="\(path)/theme" Target="../theme/theme1.xml"/></Relationships>
        """.utf8)
    parts["ppt/slideLayouts/slideLayout1.xml"] = Data("""
        <sldLayout><cSld><spTree>\(title("Layout"))</spTree></cSld></sldLayout>
        """.utf8)
    for i in 1...4 {
        let hide = i == 3 ? #" showMasterSp="0""# : ""
        let bg = i == 4 ? #"<bg><bgPr><solidFill><srgbClr val="123456"/></solidFill></bgPr></bg>"# : ""
        parts["ppt/slides/slide\(i).xml"] = Data("""
            <sld\(hide)><cSld>\(bg)<spTree>\(title("Page \(i)"))</spTree></cSld></sld>
            """.utf8)
    }
    let imported = try Deck.importingPowerPoint(OfficeArchive.write(parts))
    let slides = imported.deck.slides
    for i in 0...1 {
        #expect(slides[i].elements.map(\.text) == ["", "", "Layout", "Page \(i + 1)"])
        #expect(slides[i].elements.compactMap(\.image) == [png, jpeg])
        #expect(slides[i].elements.first?.width == imported.deck.width)
    }
    #expect(slides[2].elements.map(\.text) == ["", "Page 3"])
    #expect(slides[3].background == 0x123456)
    #expect(slides[3].elements.compactMap(\.image) == [jpeg])
    #expect(imported.warnings.contains { $0.contains("Master and layout") })
}

private func tableDeck(_ content: String) throws -> Data {
    var parts = try OfficeArchive.read(Deck().pptx())
    parts["ppt/slides/slide1.xml"] = Data("""
        <sld><cSld><spTree><graphicFrame>
        <xfrm><off x="127000" y="254000"/><ext cx="3810000" cy="1524000"/></xfrm>
        <graphic><graphicData><tbl>\(content)</tbl></graphicData></graphic>
        </graphicFrame></spTree></cSld></sld>
        """.utf8)
    return try OfficeArchive.write(parts)
}

@Test func powerpointMergedTableCellsRemainEditableInReadingOrder() throws {
    let package = try tableDeck("""
        <tblPr firstRow="1"><tableStyleId>built-in</tableStyleId></tblPr>
        <tblGrid><gridCol w="1270000"/><gridCol w="2540000"/></tblGrid>
        <tr h="508000">
        <tc gridSpan="2"><txBody><p><pPr algn="ctr"/><r><t>Heading</t></r></p></txBody>
        <tcPr anchor="ctr"><solidFill><srgbClr val="123456"/></solidFill></tcPr></tc>
        <tc hMerge="1"/>
        </tr>
        <tr h="508000">
        <tc rowSpan="2"><txBody><p><r><t>Q1</t></r></p></txBody></tc>
        <tc><txBody><p><r><t>Total </t></r><r><rPr b="1"/><t>78</t></r></p></txBody>
        <tcPr anchor="b"><lnT w="25400"><solidFill><srgbClr val="123456"/></solidFill></lnT></tcPr></tc>
        </tr>
        <tr h="508000"><tc vMerge="1"/><tc><txBody><p><r><t>Done</t></r></p></txBody></tc></tr>
        """)
    let result = try Deck.importingPowerPoint(package)
    #expect(result.warnings.contains { $0.contains("Tables became editable") })
    var deck = result.deck
    let cells = deck.slides[0].elements
    #expect(cells.map(\.text) == ["Heading", "Q1", "Total 78", "Done"])
    #expect(cells.allSatisfy { $0.kind == .rectangle })
    #expect(cells.map(\.x) == [10, 10, 110, 110])
    #expect(cells.map(\.y) == [20, 60, 60, 100])
    #expect(cells.map(\.width) == [300, 100, 200, 200])
    #expect(cells.map(\.height) == [40, 80, 40, 40])
    #expect(cells.first?.fill == 0x123456)
    #expect(cells.first?.alignment == .center)
    let amount = try #require(cells.first { $0.text == "Total 78" })
    #expect(amount.verticalAlignment == .bottom)
    #expect(amount.runs.last?.bold == true)
    #expect(amount.strokeWidth == 2 && amount.stroke == 0x123456)
    deck.slides[0].elements[2].runs[1].text = "81"
    let edited = try Deck.importingPowerPoint(deck.pptx())
    #expect(edited.deck.slides[0].elements.map(\.text) == ["Heading", "Q1", "Total 81", "Done"])
    #expect(edited.deck.slides == deck.slides)
}

@Test func powerpointRejectsOutOfRangeTableSpansAndCellCounts() throws {
    let oversized = String(repeating: #"<gridCol w="1"/>"#, count: Deck.elementLimit + 1)
    let package = try tableDeck("<tblGrid>\(oversized)</tblGrid><tr/>")
    #expect(throws: DeckFailure.elements) { try Deck.importingPowerPoint(package) }
    let invalid = try tableDeck("""
        <tblGrid><gridCol w="1270000"/></tblGrid>
        <tr h="127000"><tc rowSpan="9223372036854775807"/></tr>
        """)
    #expect(throws: DeckFailure.size) { try Deck.importingPowerPoint(invalid) }
}

/// A small JPEG with ordinary application-specific metadata, padded to exercise byte limits.
private func jpegWithMetadata(length: Int) throws -> Data {
    let (_, jpeg) = try presentationPictures()
    var out = Data(jpeg.prefix(2))
    var left = length - jpeg.count
    while left > 0 {
        let chunk = min(65_536, left)
        let size = chunk - 2
        out.append(contentsOf: [0xff, 0xef, UInt8(size >> 8), UInt8(size & 255)])
        out.append(Data(repeating: 0x41, count: chunk - 4))
        left -= chunk
    }
    out.append(jpeg.dropFirst(2))
    return out
}

@Test func powerpointRepeatedLogoOnlyConsumesOnePictureBudget() throws {
    let image = try jpegWithMetadata(length: 128 * 1024)
    let logo = SlideElement(kind: .image, x: 815, y: 452, width: 72, height: 72, image: image)
    let slides = (1...100).map { Slide(elements: [logo], notes: "Page \($0)") }
    let original = Deck(slides: slides)
    var parts = try OfficeArchive.read(original.pptx())
    #expect(parts.keys.filter { $0.hasPrefix("ppt/media/") }.count == 1)
    let (_, plain) = try presentationPictures()
    #expect(parts["ppt/media/image1.jpg"] == plain)
    // Some editors emit separate image parts containing identical bytes.
    // Restore the large metadata on both parts to exercise the import budget.
    parts["ppt/media/image1.jpg"] = image
    parts["ppt/media/copy.jpg"] = image
    let name = "ppt/slides/_rels/slide100.xml.rels"
    let rels = String(decoding: try #require(parts[name]), as: UTF8.self)
    parts[name] = Data(rels.replacingOccurrences(of: "image1.jpg", with: "copy.jpg").utf8)
    let first = try Deck.importingPowerPoint(OfficeArchive.write(parts))
    #expect(first.deck == original)
    let second = try Deck.importingPowerPoint(first.deck.pptx())
    var expected = original
    for i in expected.slides.indices { expected.slides[i].elements[0].image = plain }
    #expect(second.deck == expected)
}

@Test func powerpointEnforcesBothUniqueAndIndividualPictureLimits() throws {
    let photo = try jpegWithMetadata(length: Deck.pictureLimit)
    var deck = Deck()
    for n in 1...3 {
        var bytes = photo
        bytes[6] = UInt8(n)
        deck.slides[0].elements.append(.init(kind: .image, x: 28, y: 12, width: 36, height: 36, image: bytes))
    }
    try deck.validate()
    let (tiny, _) = try presentationPictures()
    deck.slides[0].elements.append(.init(kind: .image, x: 0, y: 0, width: 45, height: 45, image: tiny))
    #expect(throws: DeckFailure.imageBudget) { try deck.pptx() }
    deck.slides[0].elements[0].image = photo + Data([0])
    #expect(throws: DeckFailure.image) { try deck.pptx() }
}

@Test func powerpointPreflightsDenseSlidesBeforeReturningAnUnreadableArchive() throws {
    let runs = (0..<Deck.runLimit).map { i in
        TextRun("x", font: "Aptos", size: 28, bold: true, italic: true, underline: true,
                strike: true, color: i.isMultiple(of: 2) ? 123 : 456, highlight: 0x445566)
    }
    let dense = SlideElement(kind: .text, x: 0, y: 0, width: 640, height: 420, runs: runs)
    let deck = Deck(slides: [Slide(), Slide(elements: [dense])])
    try deck.validate()
    do {
        _ = try deck.pptx()
        Issue.record("The generated slide exceeds the shared XML reader’s limits.")
    } catch {
        #expect(error.localizedDescription.contains("Slide 2"))
    }
}

@Test func powerpointKeepsOnlyOneRasterFallbackForSVG() throws {
    let (png, _) = try presentationPictures()
    let image = SlideElement(kind: .image, x: 30, y: 25, width: 60, height: 40, image: png)
    var parts = try OfficeArchive.read(Deck(slides: [Slide(elements: [image])]).pptx())
    let rels = "ppt/slides/_rels/slide1.xml.rels"
    let path = "ppt/slides/slide1.xml"
    let svg = #"<Relationship Id="vector" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/mark.svg"/>"#
    let links = String(decoding: try #require(parts[rels]), as: UTF8.self)
    parts[rels] = Data(links.replacingOccurrences(of: "</Relationships>", with: svg + "</Relationships>").utf8)
    parts["ppt/media/mark.svg"] = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10"/>"#.utf8)
    func picture(_ id: String, vector: Bool = false) -> String {
        let extra = vector ? #"<extLst><ext><svgBlip r:embed="vector"/></ext></extLst>"# : ""
        return """
            <pic><blipFill><blip r:embed="\(id)">\(extra)</blip></blipFill>
            <spPr><xfrm><off x="381000" y="317500"/><ext cx="762000" cy="508000"/></xfrm></spPr></pic>
            """
    }
    let both = picture("rId2", vector: true)
    let alternate = """
        <AlternateContent><Choice Requires="asvg">\(both)</Choice>
        <Fallback>\(picture("rId2"))</Fallback></AlternateContent>
        """
    for content in [both, alternate, picture("vector")] {
        parts[path] = Data("""
            <sld xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
            <cSld><spTree>\(content)</spTree></cSld></sld>
            """.utf8)
        let read = try Deck.importingPowerPoint(OfficeArchive.write(parts))
        #expect(read.warnings.contains { $0.contains("SVG") })
        #expect(read.deck.slides.first?.elements == (content == picture("vector") ? [] : [image]))
    }
}

@Test func powerpointNotesInheritRomanListsAndReportFlattenedStyles() throws {
    var parts = try OfficeArchive.read(Deck(slides: [.init(notes: "Notes")]).pptx())
    parts["ppt/notesMasters/notesMaster1.xml"] = Data("""
        <notesMaster><notesStyle><lvl1pPr><buAutoNum type="romanUcPeriod" startAt="4"/></lvl1pPr>
        <lvl2pPr><buAutoNum type="romanLcParenR"/></lvl2pPr></notesStyle></notesMaster>
        """.utf8)
    parts["ppt/notesSlides/notesSlide1.xml"] = Data("""
        <notes><cSld><spTree><sp><nvSpPr><nvPr><ph type="body"/></nvPr></nvSpPr><txBody>
        <p><r><rPr b="1"/><t>Discuss</t></r></p>
        <p><pPr lvl="1"/><r><t>Detail</t></r></p>
        <p><r><t>Review</t></r></p>
        <p><pPr><buNone/></pPr><r><t>End</t></r></p>
        </txBody></sp><pic/></spTree></cSld></notes>
        """.utf8)
    let result = try Deck.importingPowerPoint(OfficeArchive.write(parts))
    #expect(result.deck.slides.first?.notes == "IV. Discuss\n    i) Detail\nV. Review\nEnd")
    #expect(result.deck.warnings.contains { $0.contains("speaker notes became plain text") })
    #expect(result.deck.warnings.contains { $0.contains("graphics in speaker notes") })
    #expect(try Deck.importingPowerPoint(result.deck.pptx()).deck.slides == result.deck.slides)
}
