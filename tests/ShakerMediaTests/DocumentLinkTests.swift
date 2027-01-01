import Foundation
@_spi(Office) import ShakerMedia
import Testing

private let wordEmail = "mailto:mail@example.org?subject=Book%20notes"
private let wordLinks = Document(blocks: [
    .paragraph(.init([TextRun("Read", link: "#bookmark:_Summary"), TextRun(" or "),
                      TextRun("write", italic: true, link: wordEmail)])),
    .paragraph(.init("Summary", kind: .heading, bookmark: "_Summary")),
    .table(.init([[.init([TextRun("Read more", link: "#bookmark:_Summary")], bookmark: "Table")]]))
])

@Test func wordPreservesHeadingLinksEmailAndTableBookmarks() throws {
    let data = try wordLinks.docx()
    let parts = try OfficeArchive.read(data)
    let rels = String(decoding: try #require(parts["word/_rels/document.xml.rels"]), as: UTF8.self)
    #expect(!rels.contains("_Summary"))
    #expect(rels.contains(wordEmail))
    let imported = try Document.importingWord(data)
    #expect(imported.warnings.isEmpty)
    #expect(imported.document == wordLinks)
    #expect(try Document(swiftSource: wordLinks.swiftSource()) == wordLinks)
    #expect(wordLinks.pdfWarnings.contains { $0.contains("Links") })
    #expect(try !String(decoding: wordLinks.pdf(), as: UTF8.self).contains(wordEmail))
    var broken = wordLinks
    broken.blocks.remove(at: 1)
    #expect(throws: DocumentFailure.missingBookmark) { try broken.docx() }
}

@Test func wordRejectsUntrustedOrMissingDestinationsWithVisibleNotices() throws {
    let parts = try OfficeArchive.read(wordLinks.docx())
    for replacement in ["#bookmark:_Summary", "mailto:a@example.org?body=No", "mailto:a@example.org?subject=%0A"] {
        var copy = parts
        let path = "word/_rels/document.xml.rels"
        let rels = String(decoding: try #require(parts[path]), as: UTF8.self)
        copy[path] = Data(rels.replacingOccurrences(of: wordEmail, with: replacement).utf8)
        let result = try Document.importingWord(OfficeArchive.write(copy))
        #expect(result.warnings.contains { $0.contains("link destinations") })
        guard case .paragraph(let first) = result.document.blocks.first else { Issue.record("No paragraph"); return }
        #expect(first.runs.first?.link == "#bookmark:_Summary")
        #expect(first.runs.last?.link == nil)
        #expect(first.text == "Read or write")
    }
    var copy = parts
    let xml = String(decoding: try #require(parts["word/document.xml"]), as: UTF8.self)
    copy["word/document.xml"] = Data(xml.replacingOccurrences(of: #"w:name="_Summary""#, with: #"w:name="Other""#).utf8)
    let result = try Document.importingWord(OfficeArchive.write(copy))
    #expect(result.warnings.contains { $0.contains("bookmarks") })
    guard case .paragraph(let first) = result.document.blocks.first else { Issue.record("No paragraph"); return }
    #expect(first.runs.first?.link == nil)
    #expect(first.runs.last?.link == wordEmail)
}
