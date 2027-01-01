import Foundation

extension Deck {
    /// Export editable DrawingML objects. Export copies omit photo metadata.
    public func pptx() throws -> Data {
        try validate()
        guard !slides.contains(where: { $0.elements.contains { $0.kind == .image && $0.image == nil } })
        else { throw MediaFailure.missingResource }
        guard width >= 72, height >= 72 else { throw PowerPointExportError.pageSize }
        var writer = PowerPointWriter()
        return try writer.write(self)
    }
}

private enum PowerPointExportError: LocalizedError {
    case pageSize, paragraphs, complexSlide(Int)

    var errorDescription: String? {
        switch self {
        case .pageSize: "PowerPoint slides must be at least 72 points wide and 72 points tall."
        case .paragraphs: "Use at most 8,192 line breaks per slide and 65,536 in this PowerPoint file."
        case let .complexSlide(index): "Slide \(index) is too complex to reopen. Split it into slides or simplify its text formatting."
        }
    }
}

private struct PowerPointWriter {
    private let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private let package = "http://schemas.openxmlformats.org/package/2006"
    private let namespaces = """
        xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" \
        xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        """
    private let group = """
        <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>\
        <p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/>\
        <a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>
        """
    private let colors = """
        <p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" \
        accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>
        """
    private let inheritedColors = "<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>"
    private var parts: [String: Data] = [:]
    private var images: [Data: String] = [:]
    private var overrides = ""

    private mutating func put(_ path: String, _ xml: String, _ type: String? = nil) {
        parts[path] = Data(xml.utf8)
        if let type {
            let mime = "application/vnd.openxmlformats-officedocument." + type + "+xml"
            overrides += #"<Override PartName="/\#(path)" ContentType="\#(mime)"/>"#
        }
    }

    private mutating func relationships(_ path: String, _ links: [(String, String)]) {
        var xml = #"<Relationships xmlns="\#(package)/relationships">"#
        for (i, link) in links.enumerated() {
            let mode = link.0 == "hyperlink" ? #" TargetMode="External""# : ""
            xml += #"<Relationship Id="rId\#(i + 1)" Type="\#(rel)/\#(link.0)" Target="\#(OfficeXML.escape(link.1))"\#(mode)/>"#
        }
        put(path, xml + "</Relationships>")
    }

    mutating func write(_ deck: Deck) throws -> Data {
        relationships("_rels/.rels", [("officeDocument", "ppt/presentation.xml")])
        masters()
        var links = [("slideMaster", "slideMasters/slideMaster1.xml"), ("notesMaster", "notesMasters/notesMaster1.xml")]
        var ids = ""
        var remainingBreaks = 65_536
        var remainingXML = 32 * 1024 * 1024
        for (index, slide) in deck.slides.enumerated() {
            // DrawingML repeats style information for each paragraph. Bound that
            // expansion before constructing the XML, including all-empty lines.
            let breaks = ([slide.notes] + slide.elements.map(\.text)).reduce(0) { count, text in
                count + text.utf8.count(where: { $0 == 10 })
            }
            guard breaks <= min(8192, remainingBreaks) else { throw PowerPointExportError.paragraphs }
            remainingBreaks -= breaks
            let n = index + 1
            links.append(("slide", "slides/slide\(n).xml"))
            ids += #"<p:sldId id="\#(256 + index)" r:id="rId\#(links.count)"/>"#
            try writeSlide(slide, n)
            // A dense slide may exceed the XML reader's element/attribute limit
            // even when the run count fits Deck. Check large parts with the
            // actual reader, without reparsing ordinary slides.
            if let bytes = parts["ppt/slides/slide\(n).xml"] {
                remainingXML -= bytes.count
                guard remainingXML >= 0,
                      bytes.count < 512 * 1024 || (try? OfficeXML.parse(bytes)) != nil else {
                    throw PowerPointExportError.complexSlide(n)
                }
            }
        }
        put("ppt/presentation.xml", """
            <p:presentation \(namespaces)>
            <p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>
            <p:notesMasterIdLst><p:notesMasterId r:id="rId2"/></p:notesMasterIdLst>
            <p:sldIdLst>\(ids)</p:sldIdLst>
            <p:sldSz cx="\(emu(deck.width))" cy="\(emu(deck.height))"/>
            <p:notesSz cx="6858000" cy="9144000"/>
            </p:presentation>
            """, "presentationml.presentation.main")
        relationships("ppt/_rels/presentation.xml.rels", links)
        put("[Content_Types].xml", """
            <Types xmlns="\(package)/content-types">
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Default Extension="xml" ContentType="application/xml"/>
            <Default Extension="png" ContentType="image/png"/>
            <Default Extension="jpg" ContentType="image/jpeg"/>
            \(overrides)</Types>
            """)
        return try OfficeArchive.write(parts)
    }

    private mutating func masters() {
        put("ppt/theme/theme1.xml", theme(), "theme")
        let blank = "<p:cSld><p:spTree>\(group)</p:spTree></p:cSld>"
        put("ppt/slideMasters/slideMaster1.xml", """
            <p:sldMaster \(namespaces)>\(blank)\(colors)
            <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>
            <p:txStyles><p:titleStyle/><p:bodyStyle/><p:otherStyle/></p:txStyles></p:sldMaster>
            """, "presentationml.slideMaster")
        let theme = ("theme", "../theme/theme1.xml")
        let master = ("slideMaster", "../slideMasters/slideMaster1.xml")
        relationships("ppt/slideMasters/_rels/slideMaster1.xml.rels", [("slideLayout", "../slideLayouts/slideLayout1.xml"), theme])
        put("ppt/slideLayouts/slideLayout1.xml", """
            <p:sldLayout \(namespaces) type="blank" preserve="1">\(blank)\(inheritedColors)</p:sldLayout>
            """, "presentationml.slideLayout")
        relationships("ppt/slideLayouts/_rels/slideLayout1.xml.rels", [master])
        put("ppt/notesMasters/notesMaster1.xml", """
            <p:notesMaster \(namespaces)>\(notesBody(""))\(colors)<p:notesStyle/></p:notesMaster>
            """, "presentationml.notesMaster")
        relationships("ppt/notesMasters/_rels/notesMaster1.xml.rels", [theme])
    }

    private func theme() -> String {
        let palette = [
            ("dk1", "000000"), ("lt1", "FFFFFF"), ("dk2", "1D2535"), ("lt2", "EEEEEE"),
            ("accent1", "336CCB"), ("accent2", "DD6633"), ("accent3", "499479"), ("accent4", "8754AE"),
            ("accent5", "CA9D29"), ("accent6", "36869B"), ("hlink", "2255CC"), ("folHlink", "654188"),
        ].map { #"<a:\#($0.0)><a:srgbClr val="\#($0.1)"/></a:\#($0.0)>"# }.joined()
        let font = #"<a:latin typeface="Arial"/><a:ea typeface=""/><a:cs typeface=""/>"#
        let fill = #"<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>"#
        let fills = String(repeating: fill, count: 3)
        let lines = [12700, 25400, 38100].map { #"<a:ln w="\#($0)">\#(fill)</a:ln>"# }.joined()
        let effects = String(repeating: "<a:effectStyle><a:effectLst/></a:effectStyle>", count: 3)
        return """
            <a:theme \(namespaces) name="Shaker"><a:themeElements>
            <a:clrScheme name="Shaker">\(palette)</a:clrScheme>
            <a:fontScheme name="Shaker"><a:majorFont>\(font)</a:majorFont><a:minorFont>\(font)</a:minorFont></a:fontScheme>
            <a:fmtScheme name="Shaker"><a:fillStyleLst>\(fills)</a:fillStyleLst><a:lnStyleLst>\(lines)</a:lnStyleLst>
            <a:effectStyleLst>\(effects)</a:effectStyleLst><a:bgFillStyleLst>\(fills)</a:bgFillStyleLst></a:fmtScheme>
            </a:themeElements></a:theme>
            """
    }

    private mutating func writeSlide(_ slide: Slide, _ n: Int) throws {
        var links = [("slideLayout", "../slideLayouts/slideLayout1.xml")]
        var shapes = ""
        for (index, element) in slide.elements.enumerated() {
            let id = index + 2
            if let bytes = element.image, element.kind == .image {
                let ext = bytes.first == 0x89 ? "png" : "jpg"
                let name: String
                if let existing = images[bytes] {
                    name = existing
                } else {
                    name = "image\(images.count + 1).\(ext)"
                    images[bytes] = name
                    parts["ppt/media/" + name] = try OfficePicture.export(bytes, name: "object \(id - 1) on slide \(n)")
                }
                links.append(("image", "../media/" + name))
                shapes += """
                    <p:pic><p:nvPicPr><p:cNvPr id="\(id)" name="Picture \(id)"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>\
                    <p:blipFill><a:blip r:embed="rId\(links.count)"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>\
                    \(properties(element, "rect"))</p:pic>
                    """
            } else {
                shapes += shape(element, id, links: &links)
            }
        }
        if !slide.notes.isEmpty {
            links.append(("notesSlide", "../notesSlides/notesSlide\(n).xml"))
            put("ppt/notesSlides/notesSlide\(n).xml", """
                <p:notes \(namespaces)>\(notesBody(slide.notes))\(inheritedColors)</p:notes>
                """, "presentationml.notesSlide")
            relationships("ppt/notesSlides/_rels/notesSlide\(n).xml.rels", [
                ("notesMaster", "../notesMasters/notesMaster1.xml"), ("slide", "../slides/slide\(n).xml"),
            ])
        }
        put("ppt/slides/slide\(n).xml", """
            <p:sld \(namespaces)><p:cSld><p:bg><p:bgPr>\(fill(slide.background))</p:bgPr></p:bg>
            <p:spTree>\(group)\(shapes)</p:spTree></p:cSld>\(inheritedColors)</p:sld>
            """, "presentationml.slide")
        relationships("ppt/slides/_rels/slide\(n).xml.rels", links)
    }

    private func notesBody(_ notes: String) -> String {
        let paragraphs = notes.components(separatedBy: "\n").map {
            "<a:p><a:r><a:t>\(OfficeXML.escape($0))</a:t></a:r></a:p>"
        }.joined()
        return """
            <p:cSld><p:spTree>\(group)
            <p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide"/><p:cNvSpPr/><p:nvPr><p:ph type="sldImg"/></p:nvPr></p:nvSpPr>
            <p:spPr><a:xfrm><a:off x="457200" y="457200"/><a:ext cx="5943600" cy="3343275"/></a:xfrm></p:spPr></p:sp>
            <p:sp><p:nvSpPr><p:cNvPr id="3" name="Notes"/><p:cNvSpPr/><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr>
            <p:spPr><a:xfrm><a:off x="457200" y="4267200"/><a:ext cx="5943600" cy="4419600"/></a:xfrm></p:spPr>
            <p:txBody><a:bodyPr/><a:lstStyle/>\(paragraphs)</p:txBody></p:sp>
            </p:spTree></p:cSld>
            """
    }

    private func emu(_ points: Double) -> Int { Int((points * 12_700).rounded()) }

    private func fill(_ rgb: UInt32?, opacity: Double = 1, tag: String = "solidFill") -> String {
        guard let rgb else { return "<a:noFill/>" }
        let hex = String(rgb, radix: 16, uppercase: true)
        let alpha = Int((opacity * 100_000).rounded())
        let end = alpha == 100_000 ? "/>" : "><a:alpha val=\"\(alpha)\"/></a:srgbClr>"
        return #"<a:\#(tag)><a:srgbClr val="\#(String(repeating: "0", count: 6 - hex.count))\#(hex)"\#(end)</a:\#(tag)>"#
    }

    private func properties(_ element: SlideElement, _ preset: String) -> String {
        let stroke = element.stroke ?? (element.kind == .line ? element.color : nil)
        return """
            <p:spPr><a:xfrm rot="\(Int((element.rotation * 60_000).rounded()))">\
            <a:off x="\(emu(element.x))" y="\(emu(element.y))"/><a:ext cx="\(emu(element.width))" cy="\(emu(element.height))"/>\
            </a:xfrm><a:prstGeom prst="\(preset)"><a:avLst/></a:prstGeom>\(fill(element.fill, opacity: element.fillOpacity))\
            <a:ln w="\(emu(element.strokeWidth))">\(fill(stroke))</a:ln></p:spPr>
            """
    }

    private func shape(_ element: SlideElement, _ id: Int, links: inout [(String, String)]) -> String {
        let name = #"<p:cNvPr id="\#(id)" name="\#(element.kind.rawValue) \#(id)"/>"#
        if element.kind == .line {
            return "<p:cxnSp><p:nvCxnSpPr>\(name)<p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr>\(properties(element, "line"))</p:cxnSp>"
        }
        let box = element.kind == .text ? #" txBox="1""# : #" txBox="0""#
        let geom = element.kind == .ellipse ? "ellipse" : "rect"
        let align = element.alignment == .center ? "ctr" : element.alignment == .right ? "r" : "l"
        let base = TextRun("", font: element.font, size: element.fontSize, bold: element.bold,
                           italic: element.italic, underline: element.underline, strike: element.strike, color: element.color)
        let defaults = #"<a:lvl1pPr algn="\#(align)"><a:buNone/>\#(style(base, tag: "defRPr"))</a:lvl1pPr>"#
        let start = #"<a:p><a:pPr algn="\#(align)"/>"#
        var paragraphs = start
        for run in element.runs.isEmpty ? [TextRun(element.text)] : element.runs {
            // Deck.validate has checked the destination. Text relationships
            // share the owning slide's ID space with pictures and notes.
            var hyperlink: Int?
            if let url = run.link {
                if case .slide(let number) = run.destination {
                    links.append(("slide", "slide\(number).xml"))
                } else {
                    links.append(("hyperlink", url))
                }
                hyperlink = links.count
            }
            let attributes = style(run, tag: "rPr", hyperlink: hyperlink)
            for (index, line) in run.text.components(separatedBy: "\n").enumerated() {
                if index > 0 { paragraphs += "</a:p>" + start }
                if !line.isEmpty {
                    paragraphs += "<a:r>\(attributes)<a:t>\(OfficeXML.escape(line))</a:t></a:r>"
                }
            }
        }
        paragraphs += "</a:p>"
        let anchor = switch element.verticalAlignment {
        case .top: "t"
        case .center: "ctr"
        case .bottom: "b"
        }
        let inset = element.textInsets
        return """
            <p:sp><p:nvSpPr>\(name)<p:cNvSpPr\(box)/><p:nvPr/></p:nvSpPr>\(properties(element, geom))\
            <p:txBody><a:bodyPr lIns="\(emu(inset.left))" tIns="\(emu(inset.top))" \
            rIns="\(emu(inset.right))" bIns="\(emu(inset.bottom))" anchor="\(anchor)"><a:noAutofit/></a:bodyPr>\
            <a:lstStyle>\(defaults)</a:lstStyle>\(paragraphs)</p:txBody></p:sp>
            """
    }

    private func style(_ run: TextRun, tag: String, hyperlink: Int? = nil) -> String {
        var attrs = "", values = ""
        if let size = run.size { attrs += " sz=\"\(Int((size * 100).rounded()))\"" }
        if let bold = run.bold { attrs += " b=\"\(bold ? 1 : 0)\"" }
        if let italic = run.italic { attrs += " i=\"\(italic ? 1 : 0)\"" }
        if let underline = run.underline { attrs += " u=\"\(underline ? "sng" : "none")\"" }
        if let strike = run.strike { attrs += " strike=\"\(strike ? "sngStrike" : "noStrike")\"" }
        if let ink = run.color { values += fill(ink) }
        if let highlight = run.highlight { values += fill(highlight, tag: "highlight") }
        if let face = run.font { values += "<a:latin typeface=\"\(OfficeXML.escape(face))\"/>" }
        if let hyperlink {
            let jump = run.destination?.isExternal == false ? #" action="ppaction://hlinksldjump""# : ""
            values += #"<a:hlinkClick r:id="rId\#(hyperlink)"\#(jump)/>"#
        }
        if attrs.isEmpty && values.isEmpty { return "" }
        return "<a:\(tag)\(attrs)>\(values)</a:\(tag)>"
    }
}
