import Foundation
@_spi(Office) import ShakerMedia
import Testing

struct DocumentWordTests {
    static let image = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEUlEQVR4nGP4z8DA8J8BSgAAGfQC/vIq8iEAAAAASUVORK5CYII=")!

    static var fixture: Document {
        Document(width: 600, height: 800, margin: 32, blocks: [
            .paragraph(.init([
                TextRun("A <sample>\t&\n\"proof\"", font: "Unlisted Face", size: 19.5, bold: false,
                        italic: true, underline: false, strike: true, color: 0x12007A, highlight: 0xDAAF89),
                TextRun("Link", link: "https://example.invalid/?a=1&b=2"),
            ], kind: .title, alignment: .right)),
            .paragraph(.init("First", kind: .number)), .paragraph(.init("Second", kind: .number)),
            .pageBreak,
            .image(.init(image, width: 144, height: 96)),
            .paragraph(.init("Café · São Tomé", kind: .subheading)),
        ], header: "Field notes", footer: "Review", pageNumbers: true)
    }

    @Test func exportIncludesEditableOfficeParts() throws {
        let doc = Self.fixture
        let bytes = try doc.docx()
        #expect(try doc.docx() == bytes)
        let parts = try OfficeArchive.read(bytes)
        for (name, data) in parts where name.hasSuffix(".xml") || name.hasSuffix(".rels") {
            _ = try OfficeXML.parse(data)
        }
        let xml = String(decoding: try #require(parts["word/document.xml"]), as: UTF8.self)
        #expect(xml.contains(#"w:ascii="Unlisted Face""#))
        #expect(xml.contains("&lt;sample&gt;"))
        #expect(xml.contains("<w:tab/>"))
        #expect(xml.contains("<w:br/>"))
        #expect(xml.contains(#"<wp:extent cx="1828800" cy="1219200"/>"#))
        #expect(parts["word/media/picture1.png"] == Self.image)
        #expect(parts["word/numbering.xml"] != nil)
        #expect(parts["word/footer1.xml"] != nil)
        #expect(parts["word/header1.xml"] != nil)
        let rels = String(decoding: try #require(parts["word/_rels/document.xml.rels"]), as: UTF8.self)
        #expect(rels.contains("https://example.invalid/?a=1&amp;b=2"))
        let missing = Document(blocks: [.image(.init(Data(), width: 30, height: 30, resource: "Resources/a.png"))])
        #expect(throws: DocumentFailure.image) { try missing.docx() }
    }
}

extension DocumentWordTests {
    @Test func importExportImportPreservesEditableRunBoundaries() throws {
        for original in [Document.starter, Self.fixture] {
            let first = try Document.importingWord(original.docx())
            #expect(first.warnings.isEmpty)
            #expect(first.document == original)
            let second = try Document.importingWord(first.document.docx())
            #expect(second.document == first.document)
            #expect(try second.document.pdf() == original.pdf())
        }
    }

    @Test func unsafeRelationshipsAndActivePartsAreNeverUsed() throws {
        let parts = try OfficeArchive.read(Self.fixture.docx())
        let key = "word/_rels/document.xml.rels"
        let rels = String(decoding: try #require(parts[key]), as: UTF8.self)
        var bad = parts
        bad[key] = Data(rels.replacingOccurrences(of: "media/picture1.png", with: "../../picture1.png").utf8)
        #expect(throws: (any Error).self) { try Document.importingWord(OfficeArchive.write(bad)) }
        bad = parts
        bad["word/vbaProject.bin"] = Data()
        #expect(throws: DocumentFailure.wordMacros) { try Document.importingWord(OfficeArchive.write(bad)) }
        bad = parts
        let types = String(decoding: try #require(parts["[Content_Types].xml"]), as: UTF8.self)
        bad["[Content_Types].xml"] = Data(types.replacingOccurrences(
            of: "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml",
            with: "application/vnd.ms-word.document.macroEnabled.main+xml").utf8)
        #expect(throws: DocumentFailure.wordMacros) { try Document.importingWord(OfficeArchive.write(bad)) }
        bad = parts
        let macro = """
            <Relationship Id="rMacro" Target="opaque.bin"
             Type="http://schemas.microsoft.com/office/2006/relationships/vbaProject"/>
            """
        bad[key] = Data(rels.replacingOccurrences(of: "</Relationships>", with: macro + "</Relationships>").utf8)
        #expect(throws: DocumentFailure.wordMacros) { try Document.importingWord(OfficeArchive.write(bad)) }
        bad = parts
        bad[key] = Data(rels.replacingOccurrences(of: "https://example.invalid", with: "file:///missing")
            .replacingOccurrences(of: "Target=\"media/picture1.png\"",
                                  with: "TargetMode=\"External\" Target=\"https://example.invalid/x.png\"").utf8)
        let sanitized = try Document.importingWord(OfficeArchive.write(bad))
        #expect(sanitized.warnings == sanitized.document.warnings)
        #expect(sanitized.warnings.contains { $0.contains("link destinations") })
        #expect(sanitized.warnings.contains { $0.contains("pictures") })
        guard case .paragraph(let first) = sanitized.document.blocks.first else {
            Issue.record("Missing first paragraph")
            return
        }
        #expect(first.runs.last?.text == "Link")
        #expect(first.runs.last?.link == nil)
        #expect(!sanitized.document.blocks.contains { if case .image = $0 { return true }; return false })
    }

    @Test func malformedAndHiddenContentIsNotCopied() throws {
        var parts = try OfficeArchive.read(Self.fixture.docx())
        let key = "word/document.xml"
        let xml = String(decoding: try #require(parts[key]), as: UTF8.self)
        let privateRun = "<w:r><w:rPr><w:vanish/></w:rPr><w:t>Hidden text</w:t></w:r>"
        let command = "<w:r><w:instrText>Ignored code</w:instrText></w:r>"
        parts[key] = Data(xml.replacingOccurrences(of: "</w:pPr>", with: "</w:pPr>" + privateRun + command).utf8)
        let result = try Document.importingWord(OfficeArchive.write(parts))
        #expect(result.warnings.contains { $0.contains("Hidden") })
        let written = String(decoding: try result.document.docx(), as: UTF8.self)
        #expect(!written.contains("Ignored code"))
        #expect(!written.contains("Hidden text"))
        for malformed in ["<w:document/>", "<!DOCTYPE document><document/>",
                          xml.replacingOccurrences(of: "w:w=\"12000\"", with: "w:w=\"NaN\"")] {
            parts[key] = Data(malformed.utf8)
            #expect(throws: (any Error).self) { try Document.importingWord(OfficeArchive.write(parts)) }
        }
    }
}

extension DocumentWordTests {
    @Test func emptyFormattingRunsBeforeObjectsDoNotAddParagraphs() throws {
        var parts = try OfficeArchive.read(Self.fixture.docx())
        let key = "word/document.xml"
        var xml = String(decoding: try #require(parts[key]), as: UTF8.self)
        let empty = "<w:r><w:rPr></w:rPr></w:r>"
        for start in ["<w:r><w:br w:type=", "<w:r><w:drawing>"] {
            xml = xml.replacingOccurrences(of: start, with: empty + start)
        }
        parts[key] = Data(xml.utf8)
        let doc = try Document.importingWord(OfficeArchive.write(parts)).document
        #expect(doc == Self.fixture)
        let blanks = Document(blocks: [.paragraph(.init("")), .pageBreak, .paragraph(.init(""))])
        #expect(try Document.importingWord(blanks.docx()).document == blanks)
    }
}

extension DocumentWordTests {
    @Test func namedStylesKeepInheritanceLocalOverridesAndIntentionalBreaks() throws {
        var parts = try OfficeArchive.read(Document.starter.docx())
        let extra = """
            <w:style w:type="paragraph" w:styleId="BodyBase">
            <w:rPr><w:rFonts w:ascii="Courier New"/><w:sz w:val="32"/><w:i/></w:rPr></w:style>
            <w:style w:type="paragraph" w:styleId="Review">
            <w:basedOn w:val="BodyBase"/><w:pPr><w:jc w:val="right"/></w:pPr>
            <w:rPr><w:color w:val="7744AA"/></w:rPr></w:style>
            <w:style w:type="character" w:styleId="Important">
            <w:rPr><w:b/><w:u w:val="single"/><w:color w:val="CA3723"/></w:rPr></w:style>
            <w:style w:type="character" w:styleId="Private"><w:rPr><w:vanish/></w:rPr></w:style>
            <w:style w:type="paragraph" w:styleId="NewPage">
            <w:basedOn w:val="Review"/><w:pPr><w:pageBreakBefore/></w:pPr></w:style>
            """
        let styles = String(decoding: try #require(parts["word/styles.xml"]), as: UTF8.self)
            .replacingOccurrences(of: "</w:styles>", with: extra + "</w:styles>")
        parts["word/styles.xml"] = Data(styles.utf8)
        let body = """
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
            <w:body><w:p><w:pPr><w:pStyle w:val="Review"/></w:pPr>
            <w:r><w:t>A violet </w:t></w:r>
            <w:r><w:rPr><w:rStyle w:val="Important"/></w:rPr><w:t>petal</w:t></w:r>
            <w:r><w:rPr><w:i w:val="0"/></w:rPr><w:t> on white paper.</w:t></w:r>
            <w:r><w:rPr><w:rStyle w:val="Private"/></w:rPr><w:t>Secret</w:t></w:r></w:p>
            <w:p><w:pPr><w:pStyle w:val="NewPage"/></w:pPr><w:r><w:t>New sheet</w:t></w:r></w:p>
            </w:body></w:document>
            """
        parts["word/document.xml"] = Data(body.utf8)
        let doc = try Document.importingWord(OfficeArchive.write(parts)).document
        #expect(doc.blocks.count == 3)
        #expect(doc.blocks[1] == .pageBreak)
        #expect(try doc.layout().count == 2)
        guard case .paragraph(let para) = doc.blocks[0] else {
            Issue.record("Missing styled paragraph")
            return
        }
        #expect(para.alignment == .right)
        #expect(para.runs == [
            TextRun("A violet ", font: "Courier New", size: 16, italic: true, color: 0x7744AA),
            TextRun("petal", font: "Courier New", size: 16, bold: true, italic: true, underline: true, color: 0xCA3723),
            TextRun(" on white paper.", font: "Courier New", size: 16, italic: false, color: 0x7744AA),
        ])
        #expect(try Document.importingWord(doc.docx()).document.blocks == doc.blocks)
        let cycle = styles.replacingOccurrences(of: "<w:basedOn w:val=\"BodyBase\"/>",
                                                with: "<w:basedOn w:val=\"NewPage\"/>")
        parts["word/styles.xml"] = Data(cycle.utf8)
        #expect(throws: DocumentFailure.invalidWord) { try Document.importingWord(OfficeArchive.write(parts)) }
    }
}

extension DocumentWordTests {
    @Test func mergedWordCellsPreserveGridAndTextWithoutDuplicatingTheHeading() throws {
        var parts = try OfficeArchive.read(Document.starter.docx())
        let body = """
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
            <w:body><w:tbl><w:tblGrid><w:gridCol w:w="4500"/><w:gridCol w:w="3000"/></w:tblGrid>
            <w:tr><w:trPr><w:tblHeader/></w:trPr>
            <w:tc><w:tcPr><w:gridSpan w:val="2"/></w:tcPr><w:p><w:r><w:t>Scores</w:t></w:r></w:p></w:tc></w:tr>
            <w:tr><w:tc><w:tcPr><w:vMerge w:val="restart"/></w:tcPr>
            <w:p><w:r><w:t>Gold</w:t></w:r></w:p><w:p><w:r><w:t>team</w:t></w:r></w:p></w:tc>
            <w:tc><w:p><w:r><w:t>48</w:t></w:r></w:p></w:tc></w:tr>
            <w:tr><w:tc><w:tcPr><w:vMerge/></w:tcPr><w:p/></w:tc>
            <w:tc><w:p><w:r><w:t>12</w:t></w:r></w:p></w:tc></w:tr>
            <w:tr><w:trPr><w:gridBefore w:val="1"/></w:trPr>
            <w:tc><w:p><w:r><w:t>Total 60</w:t></w:r></w:p></w:tc></w:tr>
            </w:tbl></w:body></w:document>
            """
        parts["word/document.xml"] = Data(body.utf8)
        let doc = try Document.importingWord(OfficeArchive.write(parts)).document
        guard case .table(let table) = doc.blocks.first else {
            Issue.record("Missing table")
            return
        }
        #expect(table.header)
        #expect(table.rows.map { $0.map(\.text) } == [
            ["Scores", ""], ["Gold\nteam", "48"], ["", "12"], ["", "Total 60"],
        ])
        #expect(doc.warnings.contains { $0.contains("Merged") })
        #expect(doc.warnings.contains { $0.contains("widths") })
        #expect(try Document.importingWord(doc.docx()).document.blocks == doc.blocks)
        for span in ["0", "-1", "17", "1000000000000000000"] {
            let bad = body.replacingOccurrences(of: "w:gridSpan w:val=\"2\"", with: "w:gridSpan w:val=\"\(span)\"")
            parts["word/document.xml"] = Data(bad.utf8)
            #expect(throws: DocumentFailure.table) { try Document.importingWord(OfficeArchive.write(parts)) }
        }
    }
}
