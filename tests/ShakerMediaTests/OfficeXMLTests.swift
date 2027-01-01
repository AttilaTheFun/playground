import Foundation
@_spi(Office) import ShakerMedia
import Testing

@Test func officeXMLReportsSeparateSizeAndComplexityBudgets() {
    func check(_ data: Data, expected: String) {
        do {
            _ = try OfficeXML.parse(data)
            Issue.record("Accepted oversized XML")
        } catch {
            #expect(error.localizedDescription.contains(expected))
            #expect(error.localizedDescription.contains("bytes"))
        }
    }
    check(Data(repeating: 32, count: (8 << 20) + 1), expected: "8,388,609 bytes")
    // 100,001 elements plus 100,000 attributes, well under the byte limit.
    let xml = "<r>" + String(repeating: "<c a='1'/>", count: 100_000) + "</r>"
    check(Data(xml.utf8), expected: "200,000 elements and attributes")
}

@Test func officeXMLReadsQualifiedAttributesAndDirectText() throws {
    let xml = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <!-- package-local data -->
    <p:sld xmlns:p="urn:p" xmlns:r="urn:r" r:id='rId1' id="a&amp;b">
      <a:t xmlns:a="urn:a" xml:space="preserve"> &#x1F30A; &lt; &#65; &amp; </a:t>
      <p:empty/>
    </p:sld>
    """
    let slide = try OfficeXML.parse(Data(("\u{feff}" + xml).utf8))
    #expect(slide.name == "sld")
    #expect(slide.attributes["r:id"] == "rId1")
    #expect(slide.attributes["id"] == "a&b")
    #expect(slide.children.map(\.name) == ["t", "empty"])
    #expect(slide.text == "\n  \n  \n")
    #expect(slide.children[0].text == " 🌊 < A & ")
    #expect(slide.children[0].attributes["xml:space"] == "preserve")
}

@Test func officeXMLNormalizesNewlinesAndDoesNotReparseReferences() throws {
    let xml = "<p a='x\r\ny\tz&#10;'>a\r\nb<![CDATA[&amp;<t>]\r]]><?skip me?>c<!--x-->&amp;lt;</p>"
    let root = try OfficeXML.parse(Data(xml.utf8))
    #expect(root.attributes["a"] == "x y z\n")
    #expect(root.text == "a\nb&amp;<t>]\nc&lt;")
    let original = "\r\n\t'Ocean' & \"sky\" <> e\u{301} 🎨"
    let escaped = OfficeXML.escape(original)
    let restored = try OfficeXML.parse(Data("<t title='\(escaped)'>\(escaped)</t>".utf8))
    #expect(restored.text.utf8.elementsEqual(original.utf8))
    #expect(restored.attributes["title"] == original)
    #expect(OfficeXML.escape("before\0after") == "before\u{fffd}after")
    let inert = "<?xml-stylesheet href='missing.css'?><s value=']]>'/>"
    #expect(try OfficeXML.parse(Data(inert.utf8)).attributes["value"] == "]]>")
}

@Test func officeXMLRejectsExternalDeclarationsMalformedMarkupAndExcessiveDepth() throws {
    for xml in [
        "", "text", "<a/><b/>", "<a>tail", "</a>", "<a></b>", "<p:a></q:a>", "<:bad/>",
        "<p:/>", "<p:q:bad/>", "<a x='1' x='2'/>", "<a id='x'attr='y'/>", "<a x='<tag>'/>",
        "<a><!-- missing</a>", "<a>]]></a>", "<a><![CDATA[x</a>", "<a>\0</a>",
        "<a>&amp</a>", "<a>&#0;</a>", "<a>&#xD800;</a>", "<a>&#99999999999999;</a>",
        "<a>&custom;</a>", "<!DOCTYPE a [<!ENTITY custom SYSTEM 'file:///no'>]><a>&custom;</a>",
        "<?xml version='1.0' encoding='utf-16'?><a/>",
        String(repeating: "<a>", count: 65) + String(repeating: "</a>", count: 65),
        "<a " + (0...256).map { "k\($0)='v'" }.joined(separator: " ") + "/>",
    ] {
        #expect(throws: (any Error).self) { try OfficeXML.parse(Data(xml.utf8)) }
    }
    #expect(throws: (any Error).self) { try OfficeXML.parse(Data([60, 97, 62, 0xff, 60, 47, 97, 62])) }
}
