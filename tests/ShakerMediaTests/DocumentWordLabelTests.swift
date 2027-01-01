import Foundation
@_spi(Office) import ShakerMedia
import Testing

struct DocumentWordLabelTests {
    @Test func pageLabelsRespectRunAndStyleVisibility() throws {
        let model = Document(blocks: [.paragraph(.init("Visible body"))],
                             header: "Field notes", footer: "Review", pageNumbers: true)
        var parts = try OfficeArchive.read(model.docx())
        let styles = """
            <w:styles>
              <w:style w:type="character" w:styleId="Private"><w:rPr><w:vanish/></w:rPr></w:style>
              <w:style w:type="paragraph" w:styleId="Draft"><w:rPr><w:vanish/></w:rPr></w:style>
            </w:styles>
            """
        let header = """
            <w:hdr><w:p>
              <w:r><w:t>Field</w:t><w:tab/></w:r>
              <w:r><w:rPr><w:vanish/></w:rPr><w:t>hidden direct</w:t></w:r>
              <w:r><w:rPr><w:rStyle w:val="Private"/></w:rPr><w:t>hidden character</w:t></w:r>
              <w:r><w:t>notes</w:t></w:r>
            </w:p></w:hdr>
            """
        let footer = """
            <w:ftr><w:p><w:pPr><w:pStyle w:val="Draft"/></w:pPr>
              <w:r><w:t>hidden paragraph</w:t></w:r>
              <w:r><w:rPr><w:vanish w:val="0"/></w:rPr><w:t>Review</w:t><w:tab/></w:r>
              <w:fldSimple w:instr="PAGE"><w:r><w:t>1</w:t></w:r></w:fldSimple>
            </w:p></w:ftr>
            """
        parts["word/styles.xml"] = Data(styles.utf8)
        parts["word/header1.xml"] = Data(header.utf8)
        parts["word/footer1.xml"] = Data(footer.utf8)
        let restored = try Document.importingWord(OfficeArchive.write(parts))
        #expect(restored.warnings.contains { $0.contains("Hidden") })
        #expect(restored.document.header == "Field notes")
        #expect(restored.document.footer == "Review")
        #expect(restored.document.pageNumbers)
        let safe = try restored.document.docx()
        #expect(!String(decoding: safe, as: UTF8.self).contains("hidden"))
        #expect(try Document.importingWord(safe).document == model)
    }
}

extension DocumentWordLabelTests {
    @Test func savedContentControlsAreEditableWithoutTheirBindings() throws {
        var parts = try OfficeArchive.read(Document(footer: "Report", pageNumbers: true).docx())
        func control(_ content: String) -> String {
            """
            <w:sdt><w:sdtPr><w:alias w:val="metadata only"/></w:sdtPr>
            <w:sdtContent>\(content)</w:sdtContent></w:sdt>
            """
        }
        let field = """
            <w:r><w:fldChar w:fldCharType="begin"/></w:r>
            <w:r><w:instrText> PAGE </w:instrText></w:r>
            <w:r><w:fldChar w:fldCharType="separate"/></w:r>
            <w:r><w:t>12</w:t></w:r>
            <w:r><w:fldChar w:fldCharType="end"/></w:r>
            """
        let page = "<w:p><w:r><w:t>Report</w:t><w:tab/></w:r>\(control(field))</w:p>"
        parts["word/footer1.xml"] = Data("<w:ftr>\(control(page))</w:ftr>".utf8)
        let run = "<w:r><w:rPr><w:b/></w:rPr><w:t>Survey</w:t></w:r>"
        let paragraph = "<w:p>\(control(run))<w:r><w:t> entry</w:t></w:r></w:p>"
        let cell = "<w:tc><w:p><w:r><w:t>Count</w:t></w:r></w:p></w:tc>"
        let table = "<w:tbl><w:tr>\(control(cell))</w:tr></w:tbl>"
        let section = #"<w:sectPr><w:footerReference w:type="default" r:id="rId1"/></w:sectPr>"#
        let body = "<w:body>\(control(paragraph))\(table)\(section)</w:body>"
        parts["word/document.xml"] = Data("<w:document>\(body)</w:document>".utf8)
        let imported = try Document.importingWord(OfficeArchive.write(parts))
        var doc = imported.document
        #expect(doc.footer == "Report" && doc.pageNumbers)
        #expect(imported.warnings.contains { $0.contains("content controls") })
        try #require(doc.blocks.count == 2)
        guard case .paragraph(var p) = doc.blocks[0], case .table(let t) = doc.blocks[1] else {
            Issue.record("Missing wrapped paragraph or table")
            return
        }
        #expect(t.rows.first?.first?.text == "Count")
        #expect(p.text == "Survey entry")
        p.runs = TextRun.replacing(p.runs, with: "Survey notes")
        #expect(p.runs.first?.bold == true)
        doc.blocks[0] = .paragraph(p)
        let saved = try doc.docx()
        let reopened = try Document.importingWord(saved).document
        #expect(reopened.blocks == doc.blocks)
        #expect(reopened.pageNumbers && reopened.footer == "Report")
        #expect(!String(decoding: saved, as: UTF8.self).contains("metadata only"))
    }
}
