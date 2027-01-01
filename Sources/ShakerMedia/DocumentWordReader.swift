import Foundation

public extension Document {
    /// Read a bounded, passive Word package. This never fetches resources,
    /// evaluates fields, runs macros or extracts package parts to disk.
    static func importingWord(_ data: Data) throws -> (document: Document, warnings: [String]) {
        var reader = WordReader(parts: try OfficeArchive.read(data))
        let document = try reader.read()
        return (document, document.warnings)
    }
}

private extension OfficeXML {
    func child(_ name: String) -> OfficeXML? { children.first { $0.name == name } }
    func attr(_ name: String) -> String? { attributes["w:" + name] ?? attributes[name] }
    var val: String? { attr("val") }
    var enabled: Bool { !["none", "false", "0", "off"].contains(val?.lowercased()) }

    var hidden: Bool? { child("vanish")?.enabled ?? child("webHidden")?.enabled }

    func descendant(_ target: String) -> OfficeXML? {
        if name == target { return self }
        for child in children {
            if let match = child.descendant(target) { return match }
        }
        return nil
    }
}

private struct WordRelationship {
    let kind: String
    let target: String

    static func read(_ data: Data, source: String) throws -> [String: Self] {
        let root = try OfficeXML.parse(data)
        guard root.name == "Relationships" else { throw DocumentFailure.invalidWord }
        var result = [String: Self]()
        var seen = Set<String>()
        for child in root.children where child.name == "Relationship" {
            guard let id = child.attributes["Id"], !id.isEmpty, id.utf8.count <= 512, seen.insert(id).inserted,
                  let type = child.attributes["Type"]?.split(separator: "/").last,
                  let path = child.attributes["Target"] else { throw DocumentFailure.invalidWord }
            let external = child.attributes["TargetMode"] == "External"
            let kind = String(type)
            if kind == "vbaProject" { throw DocumentFailure.wordMacros }
            if external {
                guard OfficeLink.relationship(child.attributes["Type"], is: "hyperlink"),
                      OfficeLink(path)?.isExternal == true else { continue }
                result[id] = Self(kind: kind, target: path)
            } else if ["officeDocument", "styles", "numbering", "header", "footer", "image", "theme"].contains(kind) {
                result[id] = Self(kind: kind, target: try OfficeArchive.resolve(path, relativeTo: source))
            }
        }
        return result
    }
}

private struct WordStyle {
    var attributes = TextRun("")
    var kind: Document.Paragraph.Kind?
    var alignment: String?
    var list: String?
    var pageBreak = false
    var hidden: Bool?
}

private extension TextRun {
    /// Word's paragraph style, character style and direct formatting stack.
    /// Keep explicit false so a run can opt out of an inherited style.
    mutating func apply(_ next: TextRun) {
        font = next.font ?? font
        size = next.size ?? size
        bold = next.bold ?? bold
        italic = next.italic ?? italic
        underline = next.underline ?? underline
        strike = next.strike ?? strike
        color = next.color ?? color
        highlight = next.highlight ?? highlight
    }

    /// Leave the editor's own default attributes inheritable. This step
    /// precedes direct formatting, which must survive even when redundant.
    mutating func inheritDefaults(_ kind: Document.Paragraph.Kind, header: Bool, link: String?) {
        if font == "Arial" { font = nil }
        if size == kind.pointSize { size = nil }
        if bold == (kind.strong || header) { bold = nil }
        if underline == (link != nil) { underline = nil }
        if color == (link == nil ? kind.ink : 0x135BA9) { color = nil }
    }
}

private struct WordReader {
    let parts: [String: Data]
    var relations = [String: WordRelationship]()
    var listKinds = [String: Document.Paragraph.Kind]()
    var styleNodes = [String: OfficeXML]()
    var styles = [String: WordStyle]()
    var defaults = WordStyle()
    var defaultParagraph = "Normal"
    var themeFonts = [String: String]()
    var issues = Set<String>()
    var runsLeft = Document.runLimit
    var textLeft = Document.textLimit
    var pictureLeft = Document.pictureBudget
    var cellsLeft = 2048

    func part(_ name: String) throws -> Data {
        guard let bytes = parts[name] else { throw DocumentFailure.invalidWord }
        return bytes
    }

    func xml(_ kind: String) throws -> OfficeXML? {
        guard let path = relations.values.first(where: { $0.kind == kind })?.target else { return nil }
        return try OfficeXML.parse(part(path))
    }

    /// Word wraps visible content in controls, including standard page
    /// numbers. Read only their saved content, never bindings or metadata.
    /// OfficeXML has already bounded the number of nodes and nesting depth.
    mutating func content(of parent: OfficeXML) -> [OfficeXML] {
        guard parent.children.contains(where: {
            switch $0.name {
            case "sdt", "ins", "moveTo", "del", "moveFrom": true
            default: false
            }
        }) else { return parent.children }
        var result = [OfficeXML]()
        func append(_ node: OfficeXML) {
            for item in node.children {
                switch item.name {
                case "sdt":
                    issues.insert("Word content controls became ordinary editable content.")
                    if let saved = item.child("sdtContent") { append(saved) }
                case "ins", "moveTo", "del", "moveFrom":
                    issues.insert("Tracked changes were flattened to their final text.")
                    if item.name == "ins" || item.name == "moveTo" { append(item) }
                default: result.append(item)
                }
            }
        }
        append(parent)
        return result
    }

    /// Walk the displayed results of fields and links, including revisions
    /// around or inside them. A link ends with its own subtree.
    mutating func inlineContent(of paragraph: OfficeXML, pageLabel: Bool = false) -> [(OfficeXML, String?)] {
        var result = [(OfficeXML, String?)]()
        func append(_ parent: OfficeXML, link: String?) {
            for item in content(of: parent) {
                switch item.name {
                case "pPr", "proofErr", "bookmarkEnd": continue
                case "bookmarkStart":
                    if pageLabel { issues.insert("Bookmarks in headers and footers were omitted.") }
                    else { result.append((item, nil)) }
                case "r": result.append((item, link))
                case "hyperlink":
                    if pageLabel {
                        issues.insert("Links in headers and footers became plain text.")
                        append(item, link: nil)
                    } else {
                        append(item, link: destination(of: item))
                    }
                case "fldSimple":
                    let code = item.attr("instr") ?? ""
                    if pageLabel && isPageNumber(code) {
                        result.append((item, nil))
                    } else {
                        issues.insert("Fields were replaced with their saved text.")
                        if code.uppercased().contains("HYPERLINK") {
                            issues.insert("Hyperlink field destinations were omitted.")
                        }
                        append(item, link: link)
                    }
                default:
                    issues.insert(pageLabel ? "Unsupported objects in headers and footers were left out."
                                            : "Unsupported inline objects were left out.")
                }
            }
        }
        append(paragraph, link: nil)
        return result
    }

    mutating func destination(of item: OfficeXML) -> String? {
        if item.attr("docLocation") == nil {
            let id = item.attributes["r:id"]
            let anchor = item.attr("anchor")
            if let id, anchor == nil, let rel = relations[id], rel.kind == "hyperlink" {
                return rel.target
            } else if id == nil, let anchor, OfficeLink.validBookmark(anchor) {
                return "#bookmark:" + anchor
            }
        }
        issues.insert("Unsupported link destinations were removed but their text was retained.")
        return nil
    }

    func isPageNumber(_ code: String) -> Bool {
        code.split(whereSeparator: \.isWhitespace).first?.uppercased() == "PAGE"
    }

    mutating func read() throws -> Document {
        let root = try WordRelationship.read(part("_rels/.rels"), source: "")
        let documents = root.values.filter { $0.kind == "officeDocument" }
        guard documents.count == 1, let path = documents.first?.target else { throw DocumentFailure.invalidWord }
        if parts.keys.contains(where: { $0.lowercased().hasSuffix("vbaproject.bin") }) {
            throw DocumentFailure.wordMacros
        }
        let types = try OfficeXML.parse(part("[Content_Types].xml"))
        let primary = types.children.filter { $0.attributes["PartName"] == "/" + path }
        if primary.contains(where: { $0.attributes["ContentType"]?.lowercased().contains("macroenabled") == true }) {
            throw DocumentFailure.wordMacros
        }
        guard types.name == "Types", primary.contains(where: {
            $0.attributes["ContentType"] == "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"
        }) else { throw DocumentFailure.invalidWord }
        let main = try OfficeXML.parse(part(path))
        guard main.name == "document", let body = main.child("body") else { throw DocumentFailure.invalidWord }
        var pieces = path.split(separator: "/").map(String.init)
        let file = pieces.removeLast()
        let relPath = (pieces + ["_rels", file + ".rels"]).joined(separator: "/")
        if let rels = parts[relPath] { relations = try WordRelationship.read(rels, source: path) }
        try readStyles()
        try readLists()
        var doc = Document(blocks: [])
        if let section = body.child("sectPr") { try readSection(section, into: &doc) }
        let outside = "Bookmarks outside paragraphs were omitted."
        var pending: String?
        for block in content(of: body) {
            if pending != nil && block.name != "p" {
                pending = nil
                issues.insert(outside)
            }
            switch block.name {
            case "p":
                var blocks = try paragraph(block)
                if let name = pending {
                    if let index = blocks.firstIndex(where: { if case .paragraph = $0 { true } else { false } }),
                       case .paragraph(var paragraph) = blocks[index], paragraph.bookmark == nil {
                        paragraph.bookmark = name
                        blocks[index] = .paragraph(paragraph)
                    } else { issues.insert(outside) }
                    pending = nil
                }
                doc.blocks += blocks
            case "tbl":
                doc.blocks.append(.table(try readTable(block)))
            case "sectPr", "bookmarkEnd": break
            case "bookmarkStart":
                if let name = block.attr("name"), OfficeLink.validBookmark(name) { pending = name }
                else { issues.insert(outside) }
            default: issues.insert("Unsupported document objects were left out.")
            }
            guard doc.blocks.count <= Document.blockLimit else { throw DocumentFailure.limit }
        }
        if pending != nil { issues.insert(outside) }
        if doc.blocks.isEmpty { doc.blocks = [.paragraph(.init(""))] }
        // Resolve only bookmarks present in the final body and table cells,
        // including headings that occur later in the file.
        var targets = Set<String>()
        var ambiguous = Set<String>()
        doc.editParagraphs { paragraph in
            guard let name = paragraph.bookmark else { return }
            if !targets.insert(name).inserted {
                ambiguous.insert(name)
                paragraph.bookmark = nil
                issues.insert("Duplicate Word bookmarks and links to them were omitted.")
            }
        }
        doc.editParagraphs { paragraph in
            for i in paragraph.runs.indices {
                if case .bookmark(let name) = paragraph.runs[i].destination,
                   !targets.contains(name) || ambiguous.contains(name) {
                    paragraph.runs[i].link = nil
                    issues.insert("Links to missing or ambiguous bookmarks became ordinary text.")
                }
            }
        }
        doc.warnings = issues.sorted()
        try doc.validate()
        return doc
    }

    mutating func readStyles() throws {
        guard let root = try xml("styles") else { return }
        if let scheme = try xml("theme")?.descendant("fontScheme") {
            for prefix in ["major", "minor"] {
                if let face = scheme.child(prefix + "Font")?.child("latin")?.attributes["typeface"],
                   !face.isEmpty, face.utf8.count <= 256 {
                    themeFonts[prefix + "HAnsi"] = face
                    themeFonts[prefix + "Ascii"] = face
                }
            }
        }
        let doc = root.child("docDefaults")
        let run = doc?.child("rPrDefault")?.child("rPr")
        defaults.attributes = formatted(run)
        defaults.hidden = run?.hidden
        defaults.alignment = doc?.child("pPrDefault")?.child("pPr")?.child("jc")?.val
        for style in root.children where style.name == "style" {
            guard let id = style.attr("styleId"), let type = style.attr("type"),
                  type == "paragraph" || type == "character" else { continue }
            guard id.utf8.count <= 512, styleNodes.count < 8192 else { throw DocumentFailure.limit }
            styleNodes[id] = style
            if type == "paragraph" && ["1", "true", "on"].contains(style.attr("default")) {
                defaultParagraph = id
            }
        }
    }

    /// Resolve only referenced chains. Limit recursion and reject cycles
    /// instead of consulting the host's installed templates or styles.
    mutating func style(_ id: String, depth: Int = 0) throws -> WordStyle {
        if let known = styles[id] { return known }
        guard let node = styleNodes[id] else { return WordStyle() }
        guard depth < 24 else { throw DocumentFailure.invalidWord }
        var value = node.attr("type") == "paragraph" ? defaults : WordStyle()
        if let parent = node.child("basedOn")?.val, styleNodes[parent] != nil {
            value = try style(parent, depth: depth + 1)
        }
        let name = (node.child("name")?.val ?? id).lowercased().filter { !$0.isWhitespace }
        if let kind = Document.Paragraph.Kind.allCases.first(where: { $0.wordStyle.lowercased() == name }) {
            value.kind = kind
        }
        let paragraph = node.child("pPr"), run = node.child("rPr")
        value.attributes.apply(formatted(run))
        value.hidden = run?.hidden ?? value.hidden
        value.alignment = paragraph?.child("jc")?.val ?? value.alignment
        value.list = paragraph?.child("numPr")?.child("numId")?.val ?? value.list
        value.pageBreak = paragraph?.child("pageBreakBefore")?.enabled ?? value.pageBreak
        styles[id] = value
        return value
    }

    mutating func readLists() throws {
        guard let root = try xml("numbering") else { return }
        var formats = [String: String]()
        for def in root.children where def.name == "abstractNum" {
            if let id = def.attr("abstractNumId") { formats[id] = def.child("lvl")?.child("numFmt")?.val }
        }
        for list in root.children where list.name == "num" {
            if let id = list.attr("numId"), let ref = list.child("abstractNumId")?.val {
                listKinds[id] = formats[ref] == "bullet" ? .bullet : .number
            }
        }
    }

    /// Page labels follow the same visibility rules as the body. Once a
    /// header is flattened to plain text it cannot carry hidden formatting.
    mutating func visibleStyle(_ properties: OfficeXML?, in base: WordStyle) throws -> WordStyle? {
        var character = WordStyle()
        if let id = properties?.child("rStyle")?.val { character = try style(id) }
        if properties?.hidden ?? character.hidden ?? base.hidden ?? false {
            issues.insert("Hidden runs were omitted.")
            return nil
        }
        return character
    }

    mutating func readSection(_ section: OfficeXML, into doc: inout Document) throws {
        if let size = section.child("pgSz") {
            if let width = size.attr("w").flatMap(Double.init) { doc.width = width / 20 }
            if let height = size.attr("h").flatMap(Double.init) { doc.height = height / 20 }
        }
        if let margins = section.child("pgMar") {
            let values = ["left", "right", "top", "bottom"].compactMap { margins.attr($0).flatMap(Double.init) }
            if let value = values.min() { doc.margin = max(0, value / 20) }
            if Set(values).count > 1 || values.contains(where: { $0 < 0 }) {
                issues.insert("Unequal or negative margins were replaced with a single margin.")
            }
        }
        for kind in ["header", "footer"] {
            let refs = section.children.filter { $0.name == kind + "Reference" }
            guard !refs.isEmpty else { continue }
            if refs.count > 1 { issues.insert("Only the default header and footer are used on every page.") }
            let reference = refs.first(where: { $0.attr("type") == "default" }) ?? refs[0]
            guard let ref = reference.attributes["r:id"], let relation = relations[ref], relation.kind == kind else {
                issues.insert("A missing header or footer was left out.")
                continue
            }
            let root = try OfficeXML.parse(part(relation.target))
            var label = ""
            var inField = false
            var separator = false
            for p in content(of: root) {
                if p.name != "p" || !label.isEmpty { issues.insert("Complex headers and footers were simplified to one line.") }
                guard p.name == "p" else { continue }
                let id = p.child("pPr")?.child("pStyle")?.val ?? defaultParagraph
                let base = styleNodes[id] == nil ? defaults : try style(id)
                separator = !label.isEmpty
                for (item, _) in inlineContent(of: p, pageLabel: true) {
                    if item.name == "fldSimple" {
                        pageField(item.attr("instr") ?? "", into: &doc)
                    } else if item.name == "r" {
                        let visible = try visibleStyle(item.child("rPr"), in: base) != nil
                        for child in item.children {
                            // Field boundaries still matter in hidden runs.
                            if child.name == "fldChar" {
                                inField = child.attr("fldCharType") != "end"
                                continue
                            }
                            guard visible else { continue }
                            switch child.name {
                            case "instrText": pageField(child.text, into: &doc)
                            case "t":
                                guard !inField, !child.text.isEmpty else { continue }
                                if separator, label.last?.isWhitespace == false,
                                   child.text.first?.isWhitespace == false { label += " " }
                                separator = false
                                label += child.text
                            case "tab", "br", "cr": separator = true
                            case "rPr": break
                            default: issues.insert("Complex headers and footers were simplified to one line.")
                            }
                        }
                    }
                }
            }
            label = label.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            if kind == "header" { doc.header = label } else { doc.footer = label }
        }
        // A number discovered in either part takes space in the footer.
        // Reserve that space only if the margin can accommodate the number.
        if doc.pageNumbers && doc.margin < Document.labelHeight {
            doc.pageNumbers = false
            issues.insert("Page numbers were omitted because the margin is less than 12 pt.")
        }
        if !doc.fitsLabel(doc.header, footer: false) {
            doc.header = ""
            issues.insert("The header was omitted because it did not fit on one line in the margin.")
        }
        if !doc.fitsLabel(doc.footer, footer: true) {
            doc.footer = ""
            issues.insert("The footer was omitted because it did not fit on one line in the margin.")
        }
    }

    mutating func pageField(_ code: String, into doc: inout Document) {
        if isPageNumber(code) {
            doc.pageNumbers = true
        } else { issues.insert("Only automatic page numbers are supported in page labels.") }
    }

    mutating func paragraph(_ p: OfficeXML) throws -> [Document.Block] {
        let props = p.child("pPr")
        let name = props?.child("pStyle")?.val ?? defaultParagraph
        let base = styleNodes[name] == nil ? defaults : try style(name)
        var kind = base.kind ?? Document.Paragraph.Kind.allCases.first { $0.wordStyle == name } ?? .body
        if kind == .body && !["Normal", "TableHeading", defaultParagraph].contains(name) {
            issues.insert("Custom paragraph styles became formatted body text.")
        }
        let list = props?.child("numPr")
        if let id = list?.child("numId")?.val ?? base.list, id != "0" {
            kind = listKinds[id] ?? .number
            if (list?.child("ilvl")?.val ?? "0") != "0" {
                issues.insert("Nested lists were flattened to one level.")
            }
        }
        let alignment: SlideElement.Alignment
        switch props?.child("jc")?.val ?? base.alignment {
        case "right", "end": alignment = .right
        case "center": alignment = .center
        case "left", "start", nil: alignment = .left
        default:
            alignment = .left
            issues.insert("Justified paragraphs were aligned left.")
        }
        if props?.child("sectPr") != nil { issues.insert("All sections use the final page layout.") }
        var result = [Document.Block]()
        var para = Document.Paragraph([], kind: kind, alignment: alignment)
        func flush(beforeObject: Bool = false) {
            guard !para.runs.isEmpty else { return }
            // Writer can emit a formatting-only run immediately before an
            // inline break or picture. It occupies no space in Word.
            if !beforeObject || para.runs.contains(where: { !$0.text.isEmpty }) {
                result.append(.paragraph(para))
                para.bookmark = nil
            }
            para.runs.removeAll()
        }
        if props?.child("pageBreakBefore")?.enabled ?? base.pageBreak { result.append(.pageBreak) }
        for (run, link) in inlineContent(of: p) {
            if run.name == "bookmarkStart" {
                if let name = run.attr("name"), OfficeLink.validBookmark(name), para.bookmark == nil {
                    para.bookmark = name
                    if !para.runs.isEmpty { issues.insert("Inline bookmarks were moved to the start of their paragraph.") }
                } else { issues.insert("Additional or unsupported bookmarks were omitted.") }
                continue
            }
            let properties = run.child("rPr")
            guard let character = try visibleStyle(properties, in: base) else { continue }
            var span = base.attributes
            span.apply(character.attributes)
            span.inheritDefaults(kind, header: name == "TableHeading", link: link)
            span.apply(formatted(properties))
            span.link = link
            var wrote = false
            func emit() throws {
                textLeft -= span.text.utf8.count + (span.font?.utf8.count ?? 0) + (link?.utf8.count ?? 0)
                runsLeft -= 1
                guard textLeft >= 0, runsLeft >= 0 else { throw DocumentFailure.limit }
                para.runs.append(span)
                span.text = ""
                wrote = true
            }
            for item in run.children {
                guard result.count < Document.blockLimit else { throw DocumentFailure.limit }
                switch item.name {
                case "rPr", "lastRenderedPageBreak": continue
                case "t": span.text += item.text
                case "tab": span.text += "\t"
                case "noBreakHyphen": span.text += "‑"
                case "br" where item.attr("type") == "page":
                    if !span.text.isEmpty { try emit() }
                    flush(beforeObject: true)
                    result.append(.pageBreak)
                    wrote = true
                case "br", "cr": span.text += "\n"
                case "drawing":
                    if !span.text.isEmpty { try emit() }
                    flush(beforeObject: true)
                    if link != nil || item.descendant("hlinkClick") != nil {
                        issues.insert("Links on pictures were omitted.")
                    }
                    if let image = try picture(item, alignment: alignment) { result.append(.image(image)) }
                    wrote = true
                case "fldChar", "instrText":
                    if item.text.uppercased().contains("HYPERLINK") {
                        issues.insert("Hyperlink field destinations were omitted.")
                    }
                    issues.insert("Fields were replaced with their saved text.")
                    wrote = true
                default: issues.insert("Unsupported inline objects were left out.")
                }
            }
            if !wrote || !span.text.isEmpty { try emit() }
        }
        flush()
        if result.isEmpty { result.append(.paragraph(para)) }
        else if para.bookmark != nil { issues.insert("Bookmarks without paragraph text were omitted.") }
        return result
    }

    mutating func picture(_ drawing: OfficeXML, alignment: SlideElement.Alignment) throws -> Document.Picture? {
        guard let blip = drawing.descendant("blip"), let id = blip.attributes["r:embed"],
              let ref = relations[id], ref.kind == "image" else {
            issues.insert("Linked pictures and unsupported drawings were omitted.")
            return nil
        }
        let data = try part(ref.target)
        guard data.count <= pictureLeft else { throw DocumentFailure.image }
        pictureLeft -= data.count
        let extent = drawing.descendant("extent")
        guard let w = extent?.attributes["cx"].flatMap(Double.init),
              let h = extent?.attributes["cy"].flatMap(Double.init) else { throw DocumentFailure.image }
        if drawing.child("anchor") != nil || drawing.descendant("srcRect") != nil {
            issues.insert("Floating or cropped pictures became uncropped image blocks.")
        }
        return Document.Picture(data, width: w / 12700, height: h / 12700, alignment: alignment)
    }

    mutating func readTable(_ table: OfficeXML) throws -> Document.Table {
        var rows = [[Document.Paragraph]]()
        var header = false
        let grid = table.child("tblGrid")?.children.filter { $0.name == "gridCol" } ?? []
        guard grid.count <= 16 else { throw DocumentFailure.table }
        if Set(grid.compactMap { $0.attr("w") }).count > 1 {
            issues.insert("Table columns were given equal widths.")
        }
        for row in content(of: table) where row.name == "tr" {
            let properties = row.child("trPr")
            if rows.isEmpty { header = properties?.child("tblHeader")?.enabled == true }
            var cells = [Document.Paragraph]()
            let leading = try columnCount(properties?.child("gridBefore"), default: 0)
            let trailing = try columnCount(properties?.child("gridAfter"), default: 0)
            guard leading + trailing < 16 else { throw DocumentFailure.table }
            if leading + trailing > 0 {
                issues.insert("Skipped table cells became blank cells.")
                cells += Array(repeating: .init(""), count: leading)
            }
            for cell in content(of: row) where cell.name == "tc" {
                let properties = cell.child("tcPr")
                let span = try columnCount(properties?.child("gridSpan"), default: 1)
                guard cells.count + span + trailing <= 16 else { throw DocumentFailure.table }
                if span > 1 || properties?.child("vMerge") != nil || properties?.child("hMerge") != nil {
                    issues.insert("Merged table cells were split into a rectangular grid.")
                }
                var value: Document.Paragraph?
                for child in content(of: cell) where child.name != "tcPr" {
                    guard child.name == "p" else {
                        issues.insert("Nested tables were omitted.")
                        continue
                    }
                    for block in try paragraph(child) {
                        guard case .paragraph(let p) = block else {
                            issues.insert("Only text was retained in table cells.")
                            continue
                        }
                        if value == nil { value = p } else {
                            runsLeft -= 1
                            guard runsLeft >= 0 else { throw DocumentFailure.limit }
                            if p.bookmark != nil { issues.insert("Additional bookmarks in table cells were omitted.") }
                            value?.runs.append(TextRun("\n"))
                            value?.runs.append(contentsOf: p.runs)
                        }
                    }
                }
                cells.append(value ?? .init(""))
                cells += Array(repeating: .init(""), count: span - 1)
            }
            guard cells.count > leading else { throw DocumentFailure.table }
            cells += Array(repeating: .init(""), count: trailing)
            cellsLeft -= cells.count
            guard cellsLeft >= 0 else { throw DocumentFailure.table }
            rows.append(cells)
        }
        return Document.Table(rows, header: header)
    }

    private func columnCount(_ node: OfficeXML?, default minimum: Int) throws -> Int {
        guard let node else { return minimum }
        guard let value = node.val.flatMap(Int.init), (minimum...16).contains(value) else {
            throw DocumentFailure.table
        }
        return value
    }

    mutating func formatted(_ props: OfficeXML?) -> TextRun {
        guard let props else { return TextRun("") }
        let font = props.child("rFonts")
        let size = props.child("sz")?.val.flatMap(Double.init).map { $0 / 2 }
        let color = props.child("color")?.val.flatMap { UInt32($0, radix: 16) }
        let fill = props.child("shd")?.attr("fill").flatMap { UInt32($0, radix: 16) }
        let highlight = props.child("highlight")?.val.flatMap { Self.palette[$0] }
        if props.child("vertAlign") != nil || props.child("caps") != nil || props.child("smallCaps") != nil {
            issues.insert("Superscripts, subscripts and capital effects were simplified.")
        }
        let theme = font?.attr("asciiTheme") ?? font?.attr("hAnsiTheme")
        let face = theme.flatMap { themeFonts[$0] } ?? font?.attr("ascii") ?? font?.attr("hAnsi")
        return TextRun("", font: face, size: size,
                       bold: props.child("b")?.enabled, italic: props.child("i")?.enabled,
                       underline: props.child("u")?.enabled, strike: props.child("strike")?.enabled,
                       color: color, highlight: highlight ?? fill)
    }

    private static let palette: [String: UInt32] = [
        "black": 0, "blue": 0x0000FF, "cyan": 0x00FFFF, "green": 0x00FF00, "magenta": 0xFF00FF,
        "red": 0xFF0000, "yellow": 0xFFFF00, "white": 0xFFFFFF, "darkBlue": 0x000080,
        "darkCyan": 0x008080, "darkGreen": 0x008000, "darkMagenta": 0x800080, "darkRed": 0x800000,
        "darkYellow": 0x808000, "darkGray": 0x808080, "lightGray": 0xC0C0C0,
    ]
}

private extension Document {
    mutating func editParagraphs(_ edit: (inout Paragraph) -> Void) {
        for index in blocks.indices {
            switch blocks[index] {
            case .paragraph(var paragraph):
                edit(&paragraph)
                blocks[index] = .paragraph(paragraph)
            case .table(var table):
                for r in table.rows.indices {
                    for c in table.rows[r].indices { edit(&table.rows[r][c]) }
                }
                blocks[index] = .table(table)
            default: continue
            }
        }
    }
}
