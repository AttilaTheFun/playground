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

    @Test func styleInheritanceAndSharedBaseline() {
        let box = SlideElement(kind: .text, x: 30, y: 50, width: 200, height: 100,
                               fontSize: 20, bold: true, alignment: .right, verticalAlignment: .bottom,
                               color: 0x101425, font: "Arial", underline: true, runs: [
                                TextRun("Big ", highlight: 0xFFAA00),
                                TextRun("small", size: 10, bold: false, underline: false, strike: true),
                               ])
        let layout = OfficeTextLayout(box)
        #expect(!layout.clipped)
        #expect(layout.height == 24)
        #expect(layout.spans.count == 2)
        #expect(layout.spans.first?.run == TextRun("Big ", font: "Arial", size: 20, bold: true, italic: false,
                                                 underline: true, strike: false, color: 0x101425, highlight: 0xFFAA00))
        #expect(layout.spans.last?.run.bold == false)
        #expect(layout.spans.last?.run.underline == false)
        #expect(layout.spans.last?.run.strike == true)
        #expect(layout.spans.first?.baseline == layout.spans.last?.baseline)
        #expect(layout.spans.first?.y == 76)
        if let small = layout.spans.last {
            #expect(abs(small.x + small.width - box.width) < 0.001)
            #expect(abs(small.y - 85.6) < 0.001)
        }
    }

    @Test func wholeWordsCanCrossStyleBoundaries() {
        let box = SlideElement(kind: .text, x: 0, y: 0, width: 36, height: 100, fontSize: 12,
                               runs: [TextRun("a fly"), TextRun("ing", bold: true), TextRun("\n\nnest")])
        let layout = OfficeTextLayout(box)
        #expect(!layout.clipped)
        #expect(layout.spans.map(\.run.text) == ["a", "fly", "ing", "nest"])
        #expect(layout.spans.dropFirst().first?.baseline == layout.spans.dropFirst(2).first?.baseline)
        #expect(abs(layout.height - 57.6) < 0.001)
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
