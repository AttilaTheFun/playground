import Foundation
import ShakerMedia
import Testing

struct DeckPDFTests {
    @Test func pagesMatchSlidesAndBinaryOffsetsResolve() throws {
        let deck = Deck(width: 640.5, height: 360, slides: [
            Slide(background: 0xFF0000, elements: [
                .init(kind: .image, x: 5, y: 2, width: 40, height: 20, image: Self.jpeg),
            ], notes: "Private notes"),
            Slide(elements: [
                .init(kind: .line, x: 30, y: 10, width: 20, height: 0, rotation: 90, color: 0x0000FF),
                .init(kind: .ellipse, x: 4, y: 22, width: 100, height: 60, fill: 0xFFFFFF, stroke: 0),
            ]),
        ])
        let data = try deck.pdf()
        #expect(try deck.pdf() == data)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.hasPrefix("%PDF-1.7\n"))
        #expect(text.hasSuffix("%%EOF\n"))
        #expect(text.contains("/Type /Pages /Count 2"))
        #expect(text.contains("/MediaBox [0 0 640.5 360]"))
        #expect(text.contains("1 0 0 rg 0 0 640.5 360 re f"))
        #expect(text.contains("0 1 -1 0 40 0 cm\n0 0 1 RG 1 w 0 0 m 20 0 l S"))
        #expect(text.components(separatedBy: " c ").count == 5)
        #expect(text.contains("h B"))
        #expect(!text.contains("Private notes"))
        #expect(!text.contains("50726976617465206e6f746573"))
        let start = try #require(Int(text.split(separator: "\n").dropLast().last ?? ""))
        let table = String(decoding: data.dropFirst(start), as: UTF8.self).split(separator: "\n")
        try #require(table.first == "xref")
        let count = try #require(Int(table[1].dropFirst(2)))
        try #require(table.count > count + 2)
        for id in 1..<count {
            let offset = try #require(Int(table[id + 2].prefix(10)))
            #expect(data.dropFirst(offset).starts(with: "\(id) 0 obj\n".utf8))
        }
    }

    @Test func measuresStyledTextWrapsAndAligns() throws {
        let deck = Deck(slides: [Slide(elements: [
            .init(kind: .text, x: 20, y: 100, width: 42, height: 48,
                  text: "Blue sky\r\nHere", fontSize: 12, bold: true, italic: true, alignment: .right),
            .init(kind: .rectangle, x: 0, y: 0, width: 100, height: 60, text: "A", fontSize: 20, alignment: .center),
        ])])
        let text = String(decoding: try deck.pdf(), as: UTF8.self)
        #expect(deck.pdfWarnings.isEmpty)
        #expect(text.contains("1 0 0 -1 15.996 11.52 Tm\n/Helvetica-BoldOblique 12 Tf <426c7565> Tj"))
        #expect(text.contains("25.92 Tm\n/Helvetica-BoldOblique 12 Tf <736b79> Tj"))
        #expect(text.contains("40.32 Tm\n/Helvetica-BoldOblique 12 Tf <48657265> Tj"))
        #expect(text.contains("1 0 0 -1 43.33 37.2 Tm\n/Helvetica 20 Tf <41> Tj"))
    }

    @Test func verticalAlignmentPositionsWrappedTextAsOneBlock() throws {
        let deck = Deck(slides: [Slide(elements: SlideElement.VerticalAlignment.allCases.map { alignment in
            .init(kind: .text, x: 20, y: 10, width: 34, height: 100,
                  text: "Hi There\n\nÅ", fontSize: 10, verticalAlignment: alignment)
        })])
        let pdf = String(decoding: try deck.pdf(), as: UTF8.self)
        #expect(deck.pdfWarnings.isEmpty)
        // Four 12-point lines including the empty paragraph leave 52 points
        // of space. The last baseline must leave room for the ring on Å.
        for baseline in ["9.6", "35.6", "61.6"] {
            #expect(pdf.contains("1 0 0 -1 0 \(baseline) Tm\n/Helvetica 10 Tf <4869> Tj"))
        }
        #expect(pdf.contains("1 0 0 -1 0 97.6 Tm\n/Helvetica 10 Tf <c5> Tj"))
    }

    @Test func extendedLettersAndSymbolsUseNamedGlyphsAndKeepTheirStyle() throws {
        let deck = Deck(slides: [Slide(elements: [
            .init(kind: .text, x: 0, y: 0, width: 800, height: 48,
                  text: "Łódź, Dvor\u{30C}ák, İstanbul", fontSize: 32, bold: true, italic: true),
            .init(kind: .text, x: 0, y: 50, width: 800, height: 48,
                  text: "≤ → √ ✓", fontSize: 32),
        ])])
        let text = String(decoding: try deck.pdf(), as: UTF8.self)
        #expect(!deck.pdfWarnings.contains { $0.contains("question marks") })
        #expect(text.contains("/BaseFont /Helvetica-BoldOblique"))
        #expect(text.contains("/Lslash/lslash"))
        #expect(text.contains("/latinBoth 32 Tf"))
        #expect(text.contains("/ActualText <feff0159>"))
        #expect(text.contains("/Symbol 32 Tf <ae> Tj"))
        #expect(text.contains("/ZapfDingbats 32 Tf <33> Tj"))
        #expect(text.contains("1 0 0 -1 0 30.72 Tm"))
    }

    @Test func labelsOnPicturesAndLinesMatchTheSlidePreview() throws {
        let deck = Deck(slides: [Slide(elements: [
            .init(kind: .image, x: 0, y: 0, width: 200, height: 60, text: "Photo",
                  verticalAlignment: .bottom, stroke: 0xFF0000, image: Self.jpeg),
            .init(kind: .line, x: 0, y: 90, width: 200, height: 60, text: "Path", verticalAlignment: .top),
        ])])
        let text = String(decoding: try deck.pdf(), as: UTF8.self)
        #expect(text.contains("54.24 Tm\n/Helvetica 24 Tf <50686f746f> Tj"))
        #expect(text.contains("23.04 Tm\n/Helvetica 24 Tf <50617468> Tj"))
        #expect(!text.contains("1 0 0 RG"))
    }

    @Test func overflowIsBoundedAndReportsHiddenLines() throws {
        let body = "Visible\n" + String(repeating: "\t", count: Deck.textLimit - 8)
        let deck = Deck(slides: [Slide(elements: [
            .init(kind: .text, x: 0, y: 0, width: 100, height: 12, text: body, fontSize: 10),
        ])])
        #expect(deck.pdfWarnings.contains { $0.contains("clipped") })
        let data = try deck.pdf()
        #expect(data.count < 2000)
        // The space itself is what caused a line break, so the next word
        // needs a clipping warning even though no letter was rendered.
        let narrow = Deck(slides: [Slide(elements: [
            .init(kind: .text, x: 0, y: 0, width: 12, height: 12, text: "Hi there", fontSize: 10),
        ])])
        #expect(narrow.pdfWarnings.contains { $0.contains("clipped") })
        #expect(String(decoding: data, as: UTF8.self).contains("<56697369626c65> Tj"))
    }

    @Test func unicodeFallbackPreservesSourceAndReportsLimitations() throws {
        var deck = Deck(slides: [Slide(elements: [
            .init(kind: .text, x: 0, y: 0, width: 940, height: 80, text: "Cafe\u{301} — € (100%) \\"),
        ])])
        #expect(deck.pdfWarnings.isEmpty)
        #expect(String(decoding: try deck.pdf(), as: UTF8.self).contains("<436166e92097208020283130302529205c>"))
        deck.slides[0].elements[0].text = "π Привет 日本語 😊\n\n\nLast"
        let text = String(decoding: try deck.pdf(), as: UTF8.self)
        #expect(text.contains("/Extended 24 Tf"))
        #expect(text.contains("/ToUnicode "))
        #expect(text.contains("/ActualText <feff65e5672c8a9e>"))
        #expect(text.contains("/ActualText <feffd83dde0a>"))
        #expect(deck.pdfWarnings.contains { $0.contains("question marks") })
        #expect(deck.pdfWarnings.contains { $0.contains("clipped") })
        #expect(deck.pdfWarnings.contains { $0.contains("East Asian") })
    }

    @Test func picturesUseLosslessPlacementAndMasks() throws {
        let deck = pictures([Self.jpeg, Self.rgba, Self.palette, Self.rgba, Self.rgb])
        let data = try deck.pdf()
        let text = String(decoding: data, as: UTF8.self)
        #expect(data.range(of: Self.jpeg) != nil)
        #expect(text.contains("/ColorSpace /DeviceGray /Filter /DCTDecode"))
        #expect(text.contains("/Filter /FlateDecode /DecodeParms << /Predictor 15 /Columns 2 /Colors 3"))
        #expect(text.components(separatedBy: "/SMask ").count == 3)
        #expect(text.components(separatedBy: "40 0 0 -20 0 20 cm /Im").count == 6)
        // RGBA and packed 2-bit palette inputs describe the same pixels.
        #expect(data.range(of: Data([255, 0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0])) != nil)
        #expect(data.range(of: Data([255, 127, 255, 0])) != nil)
    }

    @Test func pngFiltersAreReversedBeforeSplittingChannels() throws {
        // One row for each PNG filter from None through Paeth. Each
        // component increases by eight per channel and two per row.
        let image = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAMAAAAFCAYAAACAcVaiAAAAKUlEQVR4nGOQV9c3t3f3D49Pzy9nVNQ0tFSAAiZk" +
            "wCwiIaMgCAUsyDIALxgGYxRJ4zcAAAAASUVORK5CYII="))
        let data = try pictures([image]).pdf()
        var colors = Data(), opacity = Data()
        for y in 0..<5 {
            for index in 0..<12 {
                let value = UInt8(31 + index * 8 + y * 2)
                if index % 4 == 3 { opacity.append(value) } else { colors.append(value) }
            }
        }
        #expect(data.range(of: colors) != nil)
        #expect(data.range(of: opacity) != nil)
        // Same dimensions and checksums valid, but one extra inflated byte.
        let overrun = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAMAAAAFCAYAAACAcVaiAAAAKklEQVR4nGOQV9c3t3f3D49Pzy9nVNQ0tFSAAiZk" +
            "wCwiIaMgCAUsyDIMADV7BmOcuFgvAAAAAElFTkSuQmCC"))
        #expect(throws: (any Error).self) { try pictures([overrun]).pdf() }
    }

    @Test func malformedInputsDoNotProducePartialPDFs() throws {
        var corrupt = Self.rgba
        corrupt[44] ^= 1
        for image in [corrupt, Data(Self.jpeg.dropLast()), Data(Self.rgba.prefix(46))] {
            let deck = pictures([image])
            try deck.validate() // Dimensions are plausible. The rest of the file is not.
            #expect(throws: (any Error).self) { try deck.pdf() }
        }
        #expect(throws: DeckFailure.size) { try Deck(width: .nan).pdf() }
        #expect(throws: DeckFailure.slideCount) { try Deck(slides: []).pdf() }
    }

    private func pictures(_ images: [Data]) -> Deck {
        Deck(slides: images.map { bytes in Slide(elements: [
            .init(kind: .image, x: 0, y: 0, width: 40, height: 20, image: bytes),
        ]) })
    }

    // Synthetic 2×2 red/green/blue/black checker and its grayscale conversion.
    private static let jpeg = Data(base64Encoded:
        "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIs" +
        "IxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAACAAIBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAAB//EABwQAAIC" +
        "AgMAAAAAAAAAAAAAAAECAwQABQYhUf/aAAgBAQAAPwAUk5Buo5GRNvfVFJCqtlwAPB3n/9k=")!
    private static let rgba = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAF0lEQVR4nAXBAQEAAACCIJ433UAkQ8EBOtIFezr++0YAAAAASUVORK5CYII=")!
    private static let palette = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACAgMAAAAP2OW3AAAADFBMVEUAAAAAAP8A/wD/AADTI47HAAAABHRSTlMA/3//" +
        "iK7YwwAAAAxJREFUeJxjeMDgAAAC5AEh4src4AAAAABJRU5ErkJggg==")!
    private static let rgb = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEUlEQVR4nGP4z8DA8J8BSgAAGfQC/vIq8iEAAAAASUVORK5CYII=")!
}
