import Foundation
import ShakerMedia
import Testing

@Test func deckSourceKeepsRunsAndWarningsAndRefusesLossyEdits() throws {
    let first = TextRun("A \"quote\"\\\nδ", font: "Geneva", size: 14.5, bold: false, italic: true, underline: true,
                        strike: false, color: 0x0A03FF, highlight: 0xAA5566, link: "https://example.org/read")
    let item = SlideElement(kind: .text, x: -4, y: 12, width: 280, height: 56,
                            bold: true, font: "Georgia", underline: true, strike: true,
                            runs: [first, TextRun("\r\na\u{2028}b\u{85}c")])
    let deck = Deck(slides: [.init(elements: [item])], warnings: ["Header", "One \"graphic\""])
    let swift = try deck.swiftSource()
    #expect(try Deck(swiftSource: swift) == deck)
    #expect(!swift.contains("text:"))
    #expect(swift.contains("bold: false"))
    #expect(swift.contains("TextRun("))
    for edit in [
        swift.replacingOccurrences(of: "bold: true", with: "text: \"old\", bold: true"),
        swift.replacingOccurrences(of: "font: \"Geneva\"", with: "font: \"Geneva\", font: \"Arial\""),
        swift.replacingOccurrences(of: "https://example.org/read", with: "file:///tmp/read"),
        swift.replacingOccurrences(of: "Header", with: #"\(read())"#),
        swift + " // Keep my work"
    ] {
        #expect(throws: (any Error).self) { try Deck(swiftSource: edit) }
    }
}

@Test func deckSourceNamesOneImmutablePictureAndResolvesItOnce() throws {
    let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+Xb3UAAAAASUVORK5CYII="))
    let photo = try Deck().picture(png)
    let original = Deck(slides: [Slide(elements: [photo, photo]), Slide(elements: [photo])])
    let result = try original.storingPictures(in: "Resources/Slides")
    let file = try #require(result.files.first)
    #expect(result.files.count == 1 && file.bytes == png && file.path.hasSuffix(".png"))
    let source = try result.deck.swiftSource()
    #expect(!source.contains(png.base64EncodedString()))
    let unresolved = try MediaDocument(swiftSource: source)
    #expect(unresolved.resourcePaths == [file.path])
    var requests = [String]()
    let resolved = try unresolved.resolving { path in
        requests.append(path)
        return file.bytes
    }
    #expect(requests == [file.path])
    #expect(resolved == .deck(result.deck))
    #expect(try result.deck.storingPictures(in: "Resources/Slides").files.isEmpty)
    #expect(throws: (any Error).self) { try unresolved.resolving { _ in Data() } }
    for path in ["Resources/../logo.png", "logo.png", "Resources/Logo.swift", "/foo.jpg", "Resources//logo.jpg"] {
        #expect(throws: (any Error).self) {
            try MediaDocument(swiftSource: source.replacingOccurrences(of: file.path, with: path))
        }
    }
}

@Test func richWordValuesRemainReadableAfterSourceAndPackageRoundTrips() throws {
    let run = TextRun("τετράδιο", font: "Georgia", size: 18, italic: true, underline: true, link: "https://example.org")
    let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEUlEQVR4nGP4z8DA8J8BSgAAGfQC/vIq8iEAAAAASUVORK5CYII="))
    let book = Document(width: 550, height: 812.25, margin: 51, blocks: [
        .paragraph(.init("Hello, world", kind: .title)),
        .paragraph(.init([run, TextRun("\t$25", strike: true)], kind: .bullet, alignment: .right)),
        .pageBreak,
        .table(.init([[.init("A"), .init("B")], [.init("West"), .init([run])]], header: false)),
        .image(.init(data, width: 192, height: 192, alignment: .left))
    ], warnings: ["Unrecognized mark"], header: "Hello", footer: "Page", pageNumbers: true)
    for item in [Document.starter, book] {
        let source = try item.swiftSource()
        let next = try Document(swiftSource: source)
        #expect(item == next)
        #expect(try next.swiftSource() == source)
        #expect(throws: (any Error).self) { try Document(swiftSource: source + "// handwritten") }
    }
    let published = try book.storingPictures(in: "Resources/Letter")
    let text = try published.document.swiftSource()
    #expect(text.contains("Resources/Letter/") && !text.contains("iVBOR"))
    let reopened = try Document(swiftSource: text)
    #expect(try reopened.resolving { _ in data } == published.document)
    #expect(throws: (any Error).self) { try reopened.resolving { _ in Data() } }
}

@Test func spreadsheetLiteralsKeepTypesFormulasAndSparseLayout() throws {
    let style = SheetStyle(bold: true, italic: true, fontSize: 14, color: 0x333333,
                           fill: 0xEEFFCC, alignment: .center, format: .dateTime)
    let book = Spreadsheet(sheets: [
        Worksheet(name: "Sales", cells: [
            SheetCell("A1", .text("=1+2")),
            SheetCell("A2", .boolean(true)),
            SheetCell("B2", .blank, style: style),
            SheetCell("C2", .number(16789.22), style: style),
            SheetCell("A3", .error("#REF!")),
            SheetCell("D5", .formula("=OTHER(B2)", cached: .number(42000)))
        ], columnWidths: [2: 90, 1: 110], rowHeights: [3: 38], mergedCells: ["A1:B1"], frozenRows: 1, frozenColumns: 1),
        Worksheet(name: "Summary", cells: [SheetCell("B2", .formula("=Sales!D5"))]),
    ], warnings: ["Historical rates"], date1904: true)
    for sheet in [Spreadsheet.starter, book] {
        let source = try sheet.swiftSource()
        let next = try Spreadsheet(swiftSource: source)
        #expect(next == sheet)
        #expect(try next.swiftSource() == source)
    }
    let source = try book.swiftSource()
    for invalid in ["2: 90, 2: 7", "2: value", "2: 1e999"] {
        #expect(throws: (any Error).self) { try Spreadsheet(swiftSource: source.replacingOccurrences(of: "2: 90", with: invalid)) }
    }
    #expect(throws: (any Error).self) { try Spreadsheet(swiftSource: source + "let x = 1") }
}
