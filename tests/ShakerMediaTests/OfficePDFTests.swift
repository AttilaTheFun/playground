import Foundation
@_spi(Office) import ShakerMedia
import Testing

struct OfficePDFTests {
    @Test func embeddedFontContainsTheSameLicenseShownInSettings() throws {
        let box = SlideElement(kind: .text, x: 0, y: 0, width: 200, height: 40, text: "ΑБ")
        let pdf = try Deck(slides: [.init(elements: [box])]).pdf()
        let header = try #require(pdf.range(of: Data("/Filter /FlateDecode /Length1 ".utf8)))
        let start = try #require(pdf[header.upperBound...].range(of: Data("\nstream\n".utf8))).upperBound
        let end = try #require(pdf[start...].range(of: Data("\nendstream".utf8))).lowerBound
        let font = try OfficeDeflate.inflateZlib(Data(pdf[start..<end]), limit: 64 * 1024)
        let license = OfficePDFTypeface.license
        #expect(license.hasPrefix("Copyright 2015 Google LLC. All Rights Reserved.\n"))
        #expect(license.contains("SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007"))
        #expect(license.hasSuffix("THE FONT SOFTWARE OR FROM OTHER DEALINGS IN THE FONT SOFTWARE.\n"))
        for text in ["Shaker Folio Regular", "ShakerFolio-Regular", license] {
            let encoded = try #require(text.data(using: .utf16BigEndian))
            #expect(font.range(of: encoded) != nil)
        }
    }

    @Test func stylesBecomePositionedTextWithDecoration() throws {
        let box = SlideElement(kind: .text, x: 0, y: 0, width: 400, height: 60, fontSize: 20, runs: [
            TextRun("Hi", font: "Courier New", italic: true, underline: true, highlight: 0xFF0000),
            TextRun(" Now", font: "Times New Roman", size: 10, bold: true, strike: true, color: 0x0000FF),
        ])
        let deck = Deck(slides: [.init(elements: [box])])
        #expect(deck.pdfWarnings.isEmpty)
        let pdf = String(decoding: try deck.pdf(), as: UTF8.self)
        #expect(pdf.contains("1 0 0 rg 0 0 24 24 re f"))
        #expect(pdf.contains("0 21 24 1 re f"))
        #expect(pdf.contains("/Courier-Oblique 20 Tf"))
        #expect(pdf.contains("0 0 1 rg BT\n1 0 0 -1 24 19.2 Tm\n/Times-Bold 10 Tf"))
        #expect(pdf.contains("24 16.2 "))
    }

    @Test func hiddenLabelsAreAbsentFromTextStreams() throws {
        let deck = Deck(width: 96, height: 96, slides: [.init(elements: [
            .init(kind: .text, x: -24, y: 0, width: 192, height: 24, fontSize: 20, font: "Courier",
                  runs: [TextRun("XXabcdefghYY")]),
            .init(kind: .text, x: 1, y: 110, width: 36, height: 22, rotation: 30, text: "🫧", fontSize: 12),
        ])])
        let pdf = String(decoding: try deck.pdf(), as: UTF8.self)
        #expect(pdf.contains("<6162636465666768> Tj"))
        #expect(!pdf.contains("5858"))
        #expect(!pdf.contains("5959"))
        #expect(!pdf.contains("/ActualText"))
        #expect(deck.pdfWarnings.contains { $0.contains("outside") })
    }
}

extension OfficePDFTests {
    @Test func embeddedGreekAndCyrillicUseOneSearchableTypeface() throws {
        let box = SlideElement(kind: .text, x: 0, y: 0, width: 550, height: 100,
                               text: "Καλημέρα κόσμε\nПривіт світе\nἈθήνα · Європа", fontSize: 20)
        let plain = Deck(slides: [.init(elements: [box]), .init(elements: [box])])
        #expect(plain.pdfWarnings.isEmpty)
        let pdf = String(decoding: try plain.pdf(), as: UTF8.self)
        #expect(pdf.components(separatedBy: "/FontFile2 ").count == 2)
        #expect(pdf.contains("/Subtype /CIDFontType2"))
        #expect(pdf.contains("/CIDToGIDMap /Identity"))
        #expect(pdf.contains("/ToUnicode "))
        #expect(pdf.contains("<1f08>"))
        #expect(pdf.contains("<0404>"))
        #expect(!pdf.contains("/ActualText "))
        var styled = plain
        styled.slides[1].elements[0].italic = true
        #expect(styled.pdfWarnings.contains { $0.contains("regular sans serif") })
        var decomposed = box
        decomposed.text = "Α\u{0313}"
        #expect(OfficeTextLayout(decomposed).spans.first?.run.text.unicodeScalars.first?.value == 0x1F08)
        let english = try Document.starter.pdf()
        #expect(!String(decoding: english, as: UTF8.self).contains("/FontFile2 "))
    }
}
