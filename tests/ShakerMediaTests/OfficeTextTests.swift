import ShakerMedia
import Testing

struct OfficeTextTests {
    @Test func linksAreLimitedToPassiveWebAddresses() {
        #expect(TextRun("Link", link: "https://example.org/document?q=one%20two").isValid)
        for value in ["file:///private/item", "/local", "ftp://example.org", "javascript:void(0)",
                      "http://", "https://u@example.org", "http://example.org/page 2"] {
            #expect(!TextRun("Link", link: value).isValid)
        }
    }

    @Test func rejectsInvalidAttributes() {
        #expect(TextRun("Ready", size: 1, color: 0xFFFFFF).isValid)
        #expect(!TextRun("No", size: .infinity).isValid)
        #expect(!TextRun("No", size: .nan).isValid)
        #expect(!TextRun("No", font: "a\nb").isValid)
        #expect(!TextRun("No", highlight: 0x1000000).isValid)
        #expect(!TextRun("No\u{0}").isValid)
    }
}

extension OfficeTextTests {
    @Test func editingKeepsTheStylesOutsideTheChange() throws {
        var item = SlideElement(kind: .text, x: 4, y: 8, width: 320, height: 100, runs: [
            TextRun("North 🦦", bold: true), TextRun(" and ", italic: true),
            TextRun("Café", color: 0x101030, link: "https://example.org")
        ])
        let end = item.runs[2]
        item.replaceText("North 🦦 or Café")
        #expect(item.runs == [TextRun("North 🦦", bold: true), TextRun(" or ", italic: true), end])
        item.replaceText("North 🦦s or Café")
        #expect(item.runs == [TextRun("North 🦦s", bold: true), TextRun(" or ", italic: true), end])
        item.replaceText("")
        #expect(item.runs == [TextRun("", bold: true)])
        item.replaceText("West")
        #expect(item.runs == [TextRun("West", bold: true)])
        #expect(TextRun.replacing([], with: "…") == [TextRun("…")])
        #expect(TextRun.replacing([TextRun("", italic: true), TextRun("")], with: "…") == [TextRun("…", italic: true)])
    }

    @Test func selectingAMixedPhraseWrapsWithoutSplittingSkippedMatches() throws {
        let fragments = [TextRun("αβ 🏞️ α", color: 0x6D20CC), TextRun("β 🎨", bold: true)]
        let first = try #require(TextRun.select("αβ", in: fragments))
        let second = try #require(TextRun.select("αβ", in: fragments, startingAt: first.end))
        #expect(second.runs.prefix(second.range.lowerBound).map(\.text) == ["αβ 🏞️ "])
        #expect(Array(second.runs[second.range]) == [TextRun("α", color: 0x6D20CC), TextRun("β", bold: true)])
        #expect(second.runs.last == TextRun(" 🎨", bold: true))
        #expect(TextRun.select("αβ", in: fragments, startingAt: second.end)?.end == first.end)
        #expect(TextRun.select("αβ", in: fragments, startingAt: -1) == nil)
        #expect(TextRun.select("π", in: fragments) == nil)
    }
}
