import Foundation

public extension Document {
    /// A WordprocessingML document with editable paragraphs, lists and tables.
    /// Pictures are self-contained. Web and email links are passive relationships.
    func docx() throws -> Data {
        try validate()
        try requirePictures()
        var writer = WordWriter(document: self)
        return try writer.export()
    }
}

extension Document.Paragraph.Kind {
    var wordStyle: String {
        switch self {
        case .body: "Normal"
        case .title: "Title"
        case .heading: "Heading1"
        case .subheading: "Heading2"
        case .bullet: "ListBullet"
        case .number: "ListNumber"
        }
    }
}

private struct WordWriter {
    let document: Document
    var parts: [String: Data] = [:]
    var relationships = ""
    var overrides = ""
    var numbers = ""
    var nextID = 0
    var numberID = 1
    var continuingNumbers = false
    var imageCount = 0
    var bookmarkID = 0

    private static let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let xml = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
    private static let namespaces = """
        xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
        xmlns:r="\(rel)" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"
        xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"
        xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"
        """
    private static func rels(_ items: String) -> Data {
        Data((xml + """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(items)</Relationships>
            """).utf8)
    }

    @discardableResult
    mutating func relate(_ type: String, _ target: String, external: Bool = false) -> String {
        nextID += 1
        let mode = external ? #" TargetMode="External""# : ""
        relationships += """
            <Relationship Id="rId\(nextID)" Type="\(Self.rel)/\(type)" Target="\(OfficeXML.escape(target))"\(mode)/>
            """
        return "rId\(nextID)"
    }

    mutating func part(_ name: String, _ kind: String, _ root: String, _ content: String) throws {
        let subtype = kind == "document" ? "document.main" : kind
        overrides += """
            <Override PartName="/word/\(name)" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.\(subtype)+xml"/>
            """
        let data = Data("\(Self.xml)<w:\(root) \(Self.namespaces)>\(content)</w:\(root)>".utf8)
        // Reject pathological expansion (e.g. a paragraph of only tabs) if
        // our bounded XML reader would not be able to reopen the result.
        _ = try OfficeXML.parse(data)
        parts["word/" + name] = data
    }

    mutating func export() throws -> Data {
        var body = ""
        for block in document.blocks {
            switch block {
            case .paragraph(let p):
                body += paragraph(p)
                continuingNumbers = p.kind == .number
                continue
            case .image(let image): body += try picture(image)
            case .pageBreak: body += #"<w:p><w:r><w:br w:type="page"/></w:r></w:p>"#
            case .table(let value): body += table(value)
            }
            continuingNumbers = false
        }
        try part("document.xml", "document", "document", "<w:body>\(body)\(try section())</w:body>")
        relate("styles", "styles.xml")
        try part("styles.xml", "styles", "styles", styles)
        relate("numbering", "numbering.xml")
        try part("numbering.xml", "numbering", "numbering", numbering)
        parts["word/_rels/document.xml.rels"] = Self.rels(relationships)
        parts["_rels/.rels"] = Self.rels("""
            <Relationship Id="rId1" Type="\(Self.rel)/officeDocument" Target="word/document.xml"/>
            """)
        parts["[Content_Types].xml"] = Data((Self.xml + """
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Default Extension="xml" ContentType="application/xml"/>
            <Default Extension="png" ContentType="image/png"/><Default Extension="jpg" ContentType="image/jpeg"/>
            \(overrides)</Types>
            """).utf8)
        return try OfficeArchive.write(parts)
    }

    func twips(_ n: Double) -> Int { Int((n * 20).rounded()) }

    func color(_ rgb: UInt32) -> String {
        let digits = String(rgb, radix: 16, uppercase: true)
        return String(repeating: "0", count: 6 - digits.count) + digits
    }

    mutating func section() throws -> String {
        var refs = ""
        let distance = max(0, twips(document.margin / 2 - 6))
        let margin = twips(document.margin)
        for (name, tag, text) in [("header", "hdr", document.header), ("footer", "ftr", document.footer)] {
            let page = name == "footer" && document.pageNumbers
            guard !text.isEmpty || page else { continue }
            let file = name + "1.xml"
            refs += "<w:\(name)Reference w:type=\"default\" r:id=\"\(relate(name, file))\"/>"
            let properties = #"<w:rPr><w:color w:val="526173"/><w:sz w:val="20"/></w:rPr>"#
            let tabs = "<w:tabs><w:tab w:val=\"right\" w:pos=\"\(twips(document.width) - 2 * margin)\"/></w:tabs>"
            var label = "<w:p><w:pPr>\(tabs)<w:spacing w:after=\"0\"/></w:pPr>"
            label += "<w:r>\(properties)<w:t xml:space=\"preserve\">\(OfficeXML.escape(text))</w:t></w:r>"
            if page {
                label += """
                    <w:r><w:tab/></w:r><w:fldSimple w:instr="PAGE"><w:r>\(properties)<w:t>1</w:t></w:r></w:fldSimple>
                    """
            }
            try part(file, name, tag, label + "</w:p>")
        }
        return """
            <w:sectPr>\(refs)<w:pgSz w:w="\(twips(document.width))" w:h="\(twips(document.height))"/>
            <w:pgMar w:top="\(margin)" w:right="\(margin)" w:bottom="\(margin)" w:left="\(margin)" w:header="\(distance)" w:footer="\(distance)" w:gutter="0"/></w:sectPr>
            """
    }

    var styles: String {
        var result = ""
        for kind in Document.Paragraph.Kind.allCases {
            let normal = kind == .body ? #" w:default="1""# : ""
            let name = kind == .heading ? "heading 1" : kind == .subheading ? "heading 2" : kind.wordStyle
            let outline = kind == .heading || kind == .subheading ? "<w:outlineLvl w:val=\"\(kind == .heading ? 0 : 1)\"/>" : ""
            result += """
                <w:style w:type="paragraph"\(normal) w:styleId="\(kind.wordStyle)">
                <w:name w:val="\(name)"/><w:qFormat/><w:pPr>
                <w:spacing w:before="\(kind.strong ? 120 : 0)" w:after="\(kind.list ? 80 : 160)"/>\(outline)</w:pPr>
                <w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial"/>\(kind.strong ? "<w:b/>" : "")
                <w:color w:val="\(color(kind.ink))"/><w:sz w:val="\(Int(kind.pointSize * 2))"/></w:rPr></w:style>
                """
        }
        return result + """
            <w:style w:type="paragraph" w:styleId="TableHeading"><w:name w:val="Table Heading"/>
            <w:basedOn w:val="Normal"/><w:rPr><w:b/></w:rPr></w:style>
            <w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/>
            <w:rPr><w:color w:val="135BA9"/><w:u w:val="single"/></w:rPr></w:style>
            """
    }

    var numbering: String {
        var result = ""
        for (id, format, label) in [(0, "bullet", "•"), (1, "decimal", "%1.")] {
            result += """
                <w:abstractNum w:abstractNumId="\(id)"><w:multiLevelType w:val="singleLevel"/>
                <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="\(format)"/><w:lvlText w:val="\(label)"/>
                <w:lvlJc w:val="left"/><w:pPr><w:tabs><w:tab w:val="num" w:pos="480"/></w:tabs>
                <w:ind w:left="480" w:hanging="360"/></w:pPr><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial"/></w:rPr>
                </w:lvl></w:abstractNum>
                """
        }
        return result + #"<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>"# + numbers
    }

    mutating func paragraph(_ p: Document.Paragraph, header: Bool = false) -> String {
        let style = header && p.kind == .body ? "TableHeading" : p.kind.wordStyle
        var xml = "<w:p><w:pPr><w:pStyle w:val=\"\(style)\"/>"
        if p.kind.list {
            if p.kind == .number && !continuingNumbers {
                numberID += 1
                numbers += """
                    <w:num w:numId="\(numberID)"><w:abstractNumId w:val="1"/><w:lvlOverride w:ilvl="0"><w:startOverride w:val="1"/></w:lvlOverride></w:num>
                    """
            }
            xml += "<w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"\(p.kind == .bullet ? 1 : numberID)\"/></w:numPr>"
        }
        xml += "<w:jc w:val=\"\(p.alignment.rawValue)\"/></w:pPr>"
        if let name = p.bookmark {
            bookmarkID += 1
            xml += #"<w:bookmarkStart w:id="\#(bookmarkID)" w:name="\#(OfficeXML.escape(name))"/>"#
        }
        for run in p.runs { xml += span(run) }
        if p.bookmark != nil { xml += #"<w:bookmarkEnd w:id="\#(bookmarkID)"/>"# }
        return xml + "</w:p>"
    }

    mutating func span(_ run: TextRun) -> String {
        var props = run.link == nil ? "" : #"<w:rStyle w:val="Hyperlink"/>"#
        if let name = run.font {
            let font = OfficeXML.escape(name)
            props += "<w:rFonts w:ascii=\"\(font)\" w:hAnsi=\"\(font)\"/>"
        }
        for (tag, enabled) in [("b", run.bold), ("i", run.italic), ("strike", run.strike)] {
            if let enabled { props += "<w:\(tag) w:val=\"\(enabled ? 1 : 0)\"/>" }
        }
        if let rgb = run.color { props += "<w:color w:val=\"\(color(rgb))\"/>" }
        if let size = run.size { props += "<w:sz w:val=\"\(Int((size * 2).rounded()))\"/>" }
        if let line = run.underline { props += "<w:u w:val=\"\(line ? "single" : "none")\"/>" }
        if let rgb = run.highlight { props += "<w:shd w:val=\"clear\" w:fill=\"\(color(rgb))\"/>" }
        var xml = "<w:r>" + (props.isEmpty ? "" : "<w:rPr>\(props)</w:rPr>")
        var text = ""
        func flush() {
            if !text.isEmpty {
                xml += "<w:t xml:space=\"preserve\">\(OfficeXML.escape(text))</w:t>"
                text = ""
            }
        }
        for c in run.text {
            if c == "\t" || c.isNewline {
                flush()
                xml += c == "\t" ? "<w:tab/>" : "<w:br/>"
            } else { text.append(c) }
        }
        flush()
        xml += "</w:r>"
        guard let link = run.link else { return xml }
        if case .bookmark(let name) = run.destination {
            return #"<w:hyperlink w:anchor="\#(OfficeXML.escape(name))">\#(xml)</w:hyperlink>"#
        }
        let id = relate("hyperlink", link, external: true)
        return "<w:hyperlink r:id=\"\(id)\">\(xml)</w:hyperlink>"
    }

    mutating func table(_ table: Document.Table) -> String {
        let columns = table.rows[0].count
        let width = twips(document.width - 2 * document.margin)
        let cell = width / columns
        var xml = "<w:tbl><w:tblPr><w:tblW w:w=\"\(width)\" w:type=\"dxa\"/><w:tblBorders>"
        for edge in ["top", "left", "bottom", "right", "insideH", "insideV"] {
            xml += "<w:\(edge) w:val=\"single\" w:sz=\"5\" w:color=\"B2C9C9\"/>"
        }
        xml += "</w:tblBorders></w:tblPr><w:tblGrid>"
        xml += String(repeating: "<w:gridCol w:w=\"\(cell)\"/>", count: columns) + "</w:tblGrid>"
        for (i, row) in table.rows.enumerated() {
            let header = i == 0 && table.header
            xml += "<w:tr><w:trPr><w:cantSplit/>" + (header ? "<w:tblHeader/>" : "") + "</w:trPr>"
            for p in row {
                xml += "<w:tc><w:tcPr><w:tcW w:w=\"\(cell)\" w:type=\"dxa\"/>"
                if header { xml += #"<w:shd w:val="clear" w:fill="D9EBE9"/>"# }
                xml += "</w:tcPr>" + paragraph(p, header: header) + "</w:tc>"
            }
            xml += "</w:tr>"
        }
        return xml + "</w:tbl>"
    }

    mutating func picture(_ image: Document.Picture) throws -> String {
        imageCount += 1
        let name = "picture\(imageCount)." + (image.data.first == 0x89 ? "png" : "jpg")
        let id = relate("image", "media/" + name)
        parts["word/media/" + name] = try OfficePicture.export(image.data, name: "picture \(imageCount)")
        let size = image.fitted(width: document.width - 2 * document.margin, height: document.height - 2 * document.margin)
        let extent = "cx=\"\(max(1, Int((size.width * 12700).rounded())))\" cy=\"\(max(1, Int((size.height * 12700).rounded())))\""
        return """
            <w:p><w:pPr><w:jc w:val="\(image.alignment.rawValue)"/></w:pPr><w:r><w:drawing>
            <wp:inline><wp:extent \(extent)/><wp:docPr id="\(imageCount)" name="\(name)"/>
            <a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">
            <pic:pic><pic:nvPicPr><pic:cNvPr id="0" name="\(name)"/><pic:cNvPicPr/></pic:nvPicPr>
            <pic:blipFill><a:blip r:embed="\(id)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
            <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext \(extent)/></a:xfrm>
            <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>
            </a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
            """
    }
}
