import Foundation

extension OfficeXML {
    subscript(ppt name: String) -> OfficeXML? { children.first { $0.name == name } }

    func relation(_ name: String) -> String? {
        attributes["r:" + name] ?? attributes.first { $0.key.hasSuffix(":" + name) }?.value
    }

    func number(_ name: String) -> Double? {
        guard let raw = attributes[name], let value = Double(raw), value.isFinite else { return nil }
        return value
    }

    func points(_ name: String) -> Double? { number(name).map { $0 / 12_700 } }

    func flag(_ name: String) -> Bool? {
        guard let value = attributes[name] else { return nil }
        return ["1", "true", "on"].contains(value)
    }

    var paragraphText: String {
        var line = ""
        for item in children {
            switch item.name {
            case "br": line.append("\n")
            case "r", "fld": line += item[ppt: "t"]?.text ?? ""
            default: break
            }
        }
        return line
    }
}

struct PowerPointTheme {
    private var palette: [String: UInt32] = ["dk1": 0, "lt1": 0xFFFFFF]
    private var map = ["bg1": "lt1", "bg2": "lt2", "tx1": "dk1", "tx2": "dk2"]
    let lines: [OfficeXML]
    private let fills: [OfficeXML]
    private let backgrounds: [OfficeXML]
    let major: String?
    let minor: String?

    init(_ theme: OfficeXML? = nil, layers: [OfficeXML] = []) {
        let elements = theme?[ppt: "themeElements"]
        major = elements?[ppt: "fontScheme"]?[ppt: "majorFont"]?[ppt: "latin"]?.attributes["typeface"]
        minor = elements?[ppt: "fontScheme"]?[ppt: "minorFont"]?[ppt: "latin"]?.attributes["typeface"]
        for entry in elements?[ppt: "clrScheme"]?.children ?? [] {
            if let value = entry[ppt: "srgbClr"]?.attributes["val"] ?? entry[ppt: "sysClr"]?.attributes["lastClr"],
               let color = UInt32(value, radix: 16), color <= 0xFFFFFF {
                palette[entry.name] = color
            }
        }
        lines = elements?[ppt: "fmtScheme"]?[ppt: "lnStyleLst"]?.children ?? []
        fills = elements?[ppt: "fmtScheme"]?[ppt: "fillStyleLst"]?.children ?? []
        backgrounds = elements?[ppt: "fmtScheme"]?[ppt: "bgFillStyleLst"]?.children ?? []
        for layer in layers.reversed() { applyColors(layer) }
    }

    mutating func applyColors(_ layer: OfficeXML) {
        if let mapping = layer[ppt: "clrMap"] ?? layer[ppt: "clrMapOvr"]?[ppt: "overrideClrMapping"] {
            for (key, value) in mapping.attributes { map[key] = value }
        }
    }

    subscript(_ name: String) -> UInt32? { palette[map[name] ?? name] }

    func fill(_ reference: OfficeXML) -> OfficeXML? {
        guard let index = Int(reference.attributes["idx"] ?? ""), index > 0 else { return nil }
        let list = index > 1000 ? backgrounds : fills
        let i = index - (index > 1000 ? 1001 : 1)
        return list.indices.contains(i) ? list[i] : nil
    }
}

extension PowerPointReader {
    func backgroundColor(_ fill: OfficeXML?, reference: OfficeXML?) -> UInt32? {
        let base = reference.flatMap(color)
        if let fill, fill.name == "solidFill" { return color(fill, placeholder: base) ?? base }
        if let fill, fill.name == "gradFill" {
            warn("Gradients were reduced to a solid color.")
            if let stop = fill[ppt: "gsLst"]?[ppt: "gs"] { return color(stop, placeholder: base) ?? base }
        }
        return base
    }

    func color(_ parent: OfficeXML) -> UInt32? {
        color(parent, placeholder: nil)
    }

    private func color(_ parent: OfficeXML, placeholder: UInt32?) -> UInt32? {
        solid(parent, placeholder: placeholder.map { ($0, 1) }, includingOpacity: false)?.rgb
    }

    private typealias Paint = (rgb: UInt32, opacity: Double)

    private func solid(_ parent: OfficeXML, placeholder: Paint? = nil, includingOpacity: Bool) -> Paint? {
        guard let item = parent.children.first(where: { $0.name.hasSuffix("Clr") }) else { return nil }
        let raw = item.attributes["val"] ?? ""
        let color: UInt32?
        var opacity = 1.0
        switch item.name {
        case "srgbClr": color = UInt32(raw, radix: 16)
        case "schemeClr":
            color = raw == "phClr" ? placeholder?.rgb : theme[raw]
            if raw == "phClr" { opacity = placeholder?.opacity ?? 1 }
        case "sysClr": color = UInt32(item.attributes["lastClr"] ?? "", radix: 16)
        case "prstClr": color = ["black": 0, "white": 0xFFFFFF, "red": 0xFF0000, "blue": 0x0000FF, "green": 0x008000][raw]
        default: color = nil
        }
        guard let color, color <= 0xFFFFFF else {
            warn("Unsupported colors were replaced with defaults.")
            return nil
        }
        if item.children.isEmpty { return (color, opacity) }
        var rgb = [16, 8, 0].map { Double((color >> $0) & 255) / 255 }
        for change in item.children {
            let ratio = min(1, max(0, (change.number("val") ?? 0) / 100_000))
            switch change.name {
            case "shade": rgb = rgb.map { $0 * ratio }
            case "tint": rgb = rgb.map { 1 - (1 - $0) * ratio }
            case "lumMod", "lumOff":
                // Rescale chroma around the new lightness, preserving hue and saturation.
                let light = ((rgb.min() ?? 0) + (rgb.max() ?? 0)) / 2
                let next = change.name == "lumMod" ? light * ratio : min(1, light + ratio)
                let scale = light == 0 || light == 1 ? 0 : min(next, 1 - next) / min(light, 1 - light)
                rgb = rgb.map { next + ($0 - light) * scale }
            case "alpha", "alphaMod", "alphaOff":
                let raw = change.attributes["val"] ?? ""
                let percentage = raw.hasSuffix("%") ? Double(raw.dropLast()).map { $0 / 100 }
                    : change.number("val").map { $0 / 100_000 }
                guard let percentage, percentage.isFinite else {
                    warn("An invalid opacity was omitted.")
                    continue
                }
                if change.name == "alpha" { opacity = percentage }
                if change.name == "alphaMod" { opacity *= percentage }
                if change.name == "alphaOff" { opacity += percentage }
                opacity = min(1, max(0, opacity))
            default: warn("Transparency and some color effects were omitted.")
            }
        }
        if opacity != 1 && !includingOpacity { warn("Transparency and some color effects were omitted.") }
        let value = rgb.reduce(UInt32(0)) { ($0 << 8) | UInt32((min(1, max(0, $1)) * 255).rounded()) }
        return (value, opacity)
    }

    func paint(_ node: OfficeXML) -> UInt32? {
        if let value = node[ppt: "solidFill"] { return color(value) }
        if let gradient = node[ppt: "gradFill"] {
            warn("Gradients were reduced to a solid color.")
            if let stop = gradient[ppt: "gsLst"]?[ppt: "gs"] { return color(stop) }
        }
        if node[ppt: "pattFill"] != nil {
            warn("Pattern fills were omitted.")
        }
        return nil
    }

    private func paint(_ layers: [OfficeXML], reference: OfficeXML?, includingOpacity: Bool) -> Paint? {
        for layer in layers {
            if layer[ppt: "noFill"] != nil || layer[ppt: "blipFill"] != nil { return nil }
            if let fill = layer[ppt: "solidFill"] {
                if let value = solid(fill, includingOpacity: includingOpacity) { return value }
            } else if let value = paint(layer) { return (value, 1) }
        }
        guard let reference, reference.attributes["idx"] != "0" else { return nil }
        let base = solid(reference, includingOpacity: includingOpacity)
        if includingOpacity, let style = theme.fill(reference), style.name == "solidFill" {
            return solid(style, placeholder: base, includingOpacity: true) ?? base
        }
        return base
    }

    func format(_ element: inout SlideElement, part: PowerPointPart, props: [OfficeXML], sources: [OfficeXML],
                style: SlideStyle, scaleX: Double, scaleY: Double) throws {
        let refs = sources.compactMap { $0[ppt: "style"] }
        let lines = props.compactMap { $0[ppt: "ln"] }
        let lineRef = refs.lazy.compactMap { $0[ppt: "lnRef"] }.first
        let fillRef = refs.lazy.compactMap { $0[ppt: "fillRef"] }.first
        let fill = paint(props, reference: fillRef, includingOpacity: true)
        element.fill = fill?.rgb
        element.fillOpacity = fill?.opacity ?? 1
        element.stroke = paint(lines, reference: lineRef, includingOpacity: false)?.rgb
        if let width = lines.lazy.compactMap({ $0.points("w") }).first {
            element.strokeWidth = width
        } else if let index = Int(lineRef?.attributes["idx"] ?? ""), index > 0, index <= theme.lines.count {
            element.strokeWidth = theme.lines[index - 1].points("w") ?? 1
        }
        if lines.contains(where: { line in
            ["headEnd", "tailEnd", "prstDash"].contains { key in
                guard let value = line[ppt: key] else { return false }
                return value.attributes["type"] != "none" && value.attributes["val"] != "solid"
            }
        }) {
            warn("Arrowheads and dashed strokes were simplified to plain lines.")
        }
        if props.contains(where: { $0[ppt: "effectLst"]?.children.isEmpty == false || $0[ppt: "sp3d"] != nil }) {
            warn("Shadows and other shape effects were omitted.")
        }
        guard let body = sources[0][ppt: "txBody"] else { return }
        let bodies = sources.compactMap { $0[ppt: "txBody"]?[ppt: "bodyPr"] }
        switch bodies.lazy.compactMap({ $0.attributes["anchor"] }).first {
        case "t": element.verticalAlignment = .top
        case "ctr": element.verticalAlignment = .center
        case "b": element.verticalAlignment = .bottom
        case nil: break
        default: warn("Distributed vertical text was simplified to a single alignment.")
        }
        let autofit = bodies.lazy.compactMap { body in
            body.children.first { ["normAutofit", "spAutoFit", "noAutofit"].contains($0.name) }
        }.first
        if autofit?.name == "spAutoFit" {
            warn("Auto-sizing text boxes retain their saved dimensions. Text may wrap differently.")
        } else if autofit?.name == "normAutofit",
                  autofit?.attributes["fontScale"] != nil || autofit?.attributes["lnSpcReduction"] != nil {
            warn("Auto-fit text uses a fixed size. Line spacing or wrapping may differ.")
        }
        let scale = min(1, max(0.01, (autofit?.number("fontScale") ?? 100_000) / 100_000))
        let markers = sources.compactMap { $0[ppt: "nvSpPr"]?[ppt: "nvPr"]?[ppt: "ph"] }
        let type = markers.lazy.compactMap { $0.attributes["type"] }.first
        let master = switch type {
        case "title", "ctrTitle": "titleStyle"
        case "dt", "ftr", "hdr", "sldNum": "otherStyle"
        default: markers.isEmpty ? "otherStyle" : "bodyStyle"
        }
        let defaults = sources.compactMap { $0[ppt: "txBody"]?[ppt: "lstStyle"] }
            + [style.styles?[ppt: master], style.defaults].compactMap { $0 }
        let font = refs.lazy.compactMap { $0[ppt: "fontRef"] }.first
        try readText(body, part: part, into: &element, defaults: defaults, font: font, scale: scale)
        guard element.kind != .line, element.kind != .image else { return }
        // Each margin inherits independently and stays in the local frame.
        // Transform it to slide points once when flattening scaled groups.
        func inset(_ key: String, scale: Double) -> Double {
            guard let body = bodies.first(where: { $0.attributes[key] != nil }) else { return 0 }
            if let value = body.points(key), (0...65_536).contains(value * scale) {
                return (value * scale * 12_700).rounded() / 12_700
            }
            warn("Negative or invalid text margins were omitted.")
            return 0
        }
        element.textInsets = .init(left: inset("lIns", scale: scaleX), top: inset("tIns", scale: scaleY),
                                   right: inset("rIns", scale: scaleX), bottom: inset("bIns", scale: scaleY))
        if !element.text.isEmpty, element.textWidth == 0 || element.textHeight == 0 {
            warn("Some text margins leave no space for the text. Reduce the margins or enlarge the shape.")
        }
    }
}
