/// Accumulate effective run styles before choosing a base for the text box.
/// Adjacent equivalent runs often come from proofing or revision boundaries.
private struct PowerPointRuns {
    var spans = [TextRun]()
    var last: TextRun?
    var first: TextRun?
    var fallback: TextRun?
    var alignment: SlideElement.Alignment?

    mutating func append(_ text: String, style: TextRun) throws {
        guard !text.isEmpty else { return }
        if style != last {
            guard spans.count < Deck.runLimit else { throw DeckFailure.text }
            last = style
            spans.append(style)
        }
        spans[spans.count - 1].text += text
    }

    func apply(to element: inout SlideElement) {
        guard var base = first ?? fallback else { return }
        // A span cannot opt out of a named base font by setting its own font to nil.
        if spans.contains(where: { $0.font == nil }) { base.font = nil }
        element.font = base.font
        element.fontSize = base.size ?? element.fontSize
        element.color = base.color ?? element.color
        element.bold = base.bold ?? false
        element.italic = base.italic ?? false
        element.underline = base.underline ?? false
        element.strike = base.strike ?? false
        if let alignment { element.alignment = alignment }
        let runs = spans.map { item in
            TextRun(item.text, font: item.font == base.font ? nil : item.font,
                    size: item.size == base.size ? nil : item.size,
                    bold: item.bold == base.bold ? nil : item.bold,
                    italic: item.italic == base.italic ? nil : item.italic,
                    underline: item.link == nil && item.underline == base.underline ? nil : item.underline,
                    strike: item.strike == base.strike ? nil : item.strike,
                    color: item.link == nil && item.color == base.color ? nil : item.color,
                    highlight: item.highlight, link: item.link)
        }
        if runs.allSatisfy({ $0 == TextRun($0.text) }) {
            element.text = runs.map(\.text).joined()
        } else {
            element.runs = runs
        }
    }
}

extension PowerPointReader {
    private func face(_ name: String?) -> String? {
        let value = switch name {
        case "+mj-lt": theme.major
        case "+mn-lt": theme.minor
        default: name
        }
        guard let value, !value.isEmpty else { return nil }
        guard TextRun("", font: value).isValid else {
            warn("Unsupported font names were omitted.")
            return nil
        }
        return value
    }

    private func applying(_ properties: OfficeXML?, to base: TextRun, scale: Double,
                          part: PowerPointPart? = nil) -> TextRun {
        guard let node = properties else { return base }
        if let shift = node.number("baseline"), shift != 0 {
            warn("Superscripts and subscripts were placed on the baseline.")
        }
        var style = base
        // Only a direct click on a text run can carry a URL. A default
        // character style must never make unrelated text into a link.
        if node[ppt: "hlinkMouseOver"] != nil || node[ppt: "hlinkHover"] != nil {
            warn("Pointer actions on text were omitted.")
        }
        func destination(_ click: OfficeXML) -> String? {
            guard click.children.isEmpty, click.attributes["anchor"] == nil, click.attributes["invalidUrl"] == nil,
                  let id = click.attributes["r:id"], !id.isEmpty else { return nil }
            if click.attributes["action"] == nil { return part?.target("hyperlink", id: id) }
            guard click.attributes["action"] == "ppaction://hlinksldjump",
                  let path = part?.target("slide", id: id), let number = slideNumbers[path] else { return nil }
            return "#slide:\(number)"
        }
        let clicks = node.children.filter { $0.name == "hlinkClick" }
        if let click = clicks.first {
            if clicks.count == 1, let url = destination(click) {
                style.link = url
                // nil on a link means the usual link appearance. Keep an
                // explicit color or disabled underline even if it matches
                // the surrounding paragraph.
                style.color = nil
                style.underline = nil
            } else {
                warn("Unsupported text links and actions were removed. Their text was retained.")
            }
        }
        if let size = node.number("sz") { style.size = max(1, (size * scale).rounded() / 100) }
        if let font = face(node[ppt: "latin"]?.attributes["typeface"]) { style.font = font }
        if let bold = node.flag("b") { style.bold = bold }
        if let italic = node.flag("i") { style.italic = italic }
        if let underline = node.attributes["u"] {
            style.underline = underline != "none"
            if !["none", "sng"].contains(underline) { warn("Decorative underlines became single lines.") }
        }
        if let strike = node.attributes["strike"] {
            style.strike = strike != "noStrike"
            if strike == "dblStrike" { warn("Double strikethrough became single strikethrough.") }
        }
        if let ink = paint(node) { style.color = ink }
        if let highlight = node[ppt: "highlight"].flatMap(color) { style.highlight = highlight }
        return style
    }

    func readText(_ body: OfficeXML, part: PowerPointPart, into element: inout SlideElement, defaults: [OfficeXML],
                  font: OfficeXML? = nil, scale: Double = 1, baseInk: UInt32? = nil) throws {
        let local = body[ppt: "lstStyle"]
        let reference = font?.attributes["idx"]
        let initial = TextRun("", font: element.font, size: max(1, (element.fontSize * scale * 100).rounded() / 100),
                              bold: element.bold, italic: element.italic, underline: element.underline,
                              strike: element.strike, color: baseInk ?? theme["tx1"] ?? element.color)
        var buffer = PowerPointRuns()
        var list = PowerPointList()
        var levels: [Int: ([OfficeXML], TextRun)] = [:]
        var leading = true
        for paragraph in body.children where paragraph.name == "p" {
            let properties = paragraph[ppt: "pPr"]
            if properties?.children.contains(where: { ["lnSpc", "spcBef", "spcAft"].contains($0.name) }) == true {
                warn("Custom line and paragraph spacing uses the editor’s default spacing.")
            }
            let level = properties?.presentationLevel ?? 0
            if levels[level] == nil {
                let key = "lvl\(level + 1)pPr"
                let inherited = defaults.flatMap { [$0[ppt: key], $0[ppt: "defPPr"]].compactMap { $0 } }
                var base = initial
                for value in inherited.reversed() {
                    base = applying(value[ppt: "defRPr"], to: base, scale: scale)
                }
                if let ink = font.flatMap(color) { base.color = ink }
                if reference == "major" { base.font = face(theme.major) ?? base.font }
                if reference == "minor" { base.font = face(theme.minor) ?? base.font }
                base = applying(local?[ppt: key]?[ppt: "defRPr"], to: base, scale: scale)
                levels[level] = (inherited, base)
            }
            guard let (inherited, base) = levels[level] else { continue }
            let values = [properties].compactMap { $0 } + inherited
            let align = values.lazy.compactMap { $0.attributes["algn"] }.first
            if let align, !["l", "ctr", "r"].contains(align) {
                warn("Justified and distributed paragraphs were left-aligned.")
            }
            let alignment: SlideElement.Alignment = align == "ctr" ? .center : align == "r" ? .right : .left
            let paragraphStyle = applying(properties?[ppt: "defRPr"], to: base, scale: scale)
            if buffer.fallback == nil {
                buffer.fallback = applying(paragraph[ppt: "endParaRPr"], to: paragraphStyle, scale: scale)
                buffer.alignment = alignment
            }
            if !leading { try buffer.append("\n", style: buffer.last ?? paragraphStyle) }
            leading = false
            let prefix = list.prefix(paragraph, level: level, levels: values, warn: warn)
            try buffer.append(prefix, style: paragraphStyle)
            for run in paragraph.children {
                if run.name == "br" {
                    try buffer.append("\n", style: buffer.last ?? paragraphStyle)
                    continue
                }
                guard run.name == "r" || run.name == "fld" else { continue }
                if run.name == "fld" { warn("Dynamic text fields were imported as plain text.") }
                let style = applying(run[ppt: "rPr"], to: paragraphStyle, scale: scale,
                                     part: run.name == "r" ? part : nil)
                guard let text = run[ppt: "t"]?.text, !text.isEmpty else {
                    if buffer.first == nil { buffer.fallback = style }
                    continue
                }
                if buffer.first == nil {
                    buffer.first = local?[ppt: "lvl1pPr"]?[ppt: "defRPr"] == nil ? style : paragraphStyle
                    if style.link != nil {
                        buffer.first?.color = paragraphStyle.color
                        buffer.first?.underline = paragraphStyle.underline
                    }
                    buffer.alignment = alignment
                } else if buffer.alignment != alignment {
                    warn("Mixed paragraph alignments use the first paragraph’s alignment.")
                }
                try buffer.append(text, style: style)
            }
        }
        buffer.apply(to: &element)
    }
}
