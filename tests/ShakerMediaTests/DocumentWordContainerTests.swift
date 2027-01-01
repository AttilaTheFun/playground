import Foundation
@_spi(Office) import ShakerMedia
import Testing

struct DocumentWordContainerTests {
    private let link = "https://example.org/notes"

    // Keep the writer's content types, but supply Word markup the editor
    // doesn't write itself. In particular, don't validate labels before import.
    private func read(_ paragraph: String, header: String = "", footer: String = "",
                      margin: Int = 54) throws -> Document {
        let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
        let r = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let seed = Document(header: header.isEmpty ? "" : "A", footer: footer.isEmpty ? "" : "B")
        var parts = try OfficeArchive.read(seed.docx())
        var refs = ""
        var rels = """
            <Relationship Id="site" Type="\(r)/hyperlink" Target="\(link)" TargetMode="External"/>
            """
        for (name, tag, text) in [("header", "hdr", header), ("footer", "ftr", footer)] where !text.isEmpty {
            parts["word/\(name)1.xml"] = Data("<w:\(tag) xmlns:w=\"\(w)\">\(text)</w:\(tag)>".utf8)
            refs += "<w:\(name)Reference w:type=\"default\" r:id=\"\(name)\"/>"
            rels += "<Relationship Id=\"\(name)\" Type=\"\(r)/\(name)\" Target=\"\(name)1.xml\"/>"
        }
        parts["word/_rels/document.xml.rels"] = Data("""
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(rels)</Relationships>
            """.utf8)
        let t = margin * 20
        parts["word/document.xml"] = Data("""
            <w:document xmlns:w="\(w)" xmlns:r="\(r)"><w:body><w:p>\(paragraph)</w:p>
              <w:sectPr>\(refs)<w:pgMar w:top="\(t)" w:right="\(t)" w:bottom="\(t)" w:left="\(t)"/></w:sectPr>
            </w:body></w:document>
            """.utf8)
        return try Document.importingWord(OfficeArchive.write(parts)).document
    }

    private func run(_ text: String) -> String { "<w:r><w:t>\(text)</w:t></w:r>" }

    @Test func linkedRevisionsAndSavedFieldResultsStayInOrder() throws {
        func linked(_ text: String) -> String { "<w:hyperlink r:id=\"site\">\(text)</w:hyperlink>" }
        func field(_ text: String) -> String { "<w:fldSimple w:instr=\"DATE\">\(text)</w:fldSimple>" }
        let body = """
            <w:ins>\(linked(run("A")))</w:ins>
            \(linked("<w:ins>\(run("B"))</w:ins>"))
            \(linked(field(run("C"))))
            <w:ins>\(field(linked(run("D"))))</w:ins>
            \(linked("<w:ins>\(field(run("E")))</w:ins>"))
            <w:moveTo>\(linked(run("F")))</w:moveTo>
            <w:del>\(linked(run("removed")))</w:del>
            \(linked("<w:moveFrom>\(run("moved"))</w:moveFrom>"))
            \(run("!"))
            """
        let doc = try read(body)
        guard case .paragraph(let p) = doc.blocks.first else { Issue.record("Missing paragraph"); return }
        #expect(p.text == "ABCDEF!")
        #expect(p.runs.filter { $0.link == link }.map(\.text).joined() == "ABCDEF")
        #expect(p.runs.last?.link == nil)
    }

    @Test func headerUsesTheFinalRevision() throws {
        let header = """
            <w:p><w:del>\(run("old"))</w:del><w:ins>\(run("New title"))</w:ins>
            <w:moveFrom>\(run("moved"))</w:moveFrom></w:p>
            """
        #expect(try read(run("Body"), header: header).header == "New title")
    }

    @Test func unsupportedMarkupInsideAValidLinkIsReported() throws {
        let math = """
            <m:oMath xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math">
              <m:r><m:t>x</m:t></m:r>
            </m:oMath>
            """
        let body = "<w:hyperlink r:id=\"site\">\(run("Read"))\(math)</w:hyperlink>"
        let doc = try read(body)
        #expect(!doc.warnings.isEmpty)
    }

    @Test func twoHeaderLinesTooWideForOneLineStillOpen() throws {
        let line = "<w:p>\(run(String(repeating: "W", count: 36)))</w:p>"
        let doc = try read(run("Body"), header: line + line)
        #expect(doc.warnings.contains { $0.contains("header was omitted") })
        #expect(doc.header.isEmpty)
        #expect(doc.blocks == [.paragraph(.init("Body"))])
        #expect(try doc.layout().count == 1)
    }

    @Test func automaticPageNumberNeedsTwelvePointsOfMargin() throws {
        let page = "<w:p><w:fldSimple w:instr=\"PAGE\">\(run("1"))</w:fldSimple></w:p>"
        let narrow = try read(run("Body"), footer: page, margin: 11)
        #expect(!narrow.pageNumbers)
        #expect(narrow.warnings.contains { $0.contains("Page numbers") })
        #expect(try narrow.layout().count == 1)
        #expect(try read(run("Body"), footer: page, margin: 12).pageNumbers)
    }

    @Test func typedHeaderFailureIsDistinctFromPageOverflow() {
        let long = String(repeating: "W", count: 120)
        #expect(throws: DocumentFailure.header) { try Document(header: long).layout() }
        #expect(throws: DocumentFailure.footer) { try Document(footer: long).layout() }
        #expect(throws: DocumentFailure.pageNumbers) { try Document(margin: 11, pageNumbers: true).layout() }
        let overflow = Document(blocks: Array(repeating: .pageBreak, count: Document.pageLimit))
        #expect(throws: DocumentFailure.layout) { try overflow.layout() }
    }

    @Test func labelsKeepSavedTextAndRespectPageNumberSpace() throws {
        let header = """
            <w:p><w:hyperlink><w:ins><w:fldSimple w:instr="DATE">\(run("May"))
            </w:fldSimple></w:ins></w:hyperlink></w:p>
            """
        let caption = String(repeating: "W", count: 52)
        let footer = "<w:p>\(run(caption))</w:p>"
        let plain = try read(run("Body"), header: header, footer: footer)
        #expect(plain.header == "May")
        #expect(plain.footer == caption)
        let number = #"<w:p><w:ins><w:fldSimple w:instr=" PAGE "/></w:ins></w:p>"#
        let numbered = try read(run("Body"), header: header, footer: footer + number)
        #expect(numbered.pageNumbers && numbered.footer.isEmpty)
        #expect(numbered.warnings.contains { $0.contains("footer was omitted") })
        #expect(try numbered.layout().count == 1)
    }
}
