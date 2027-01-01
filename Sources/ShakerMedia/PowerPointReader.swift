import Foundation

extension Deck {
    /// Read only related package parts. Unsupported slide content is reported to the caller.
    public static func importingPowerPoint(_ data: Data) throws -> (deck: Deck, warnings: [String]) {
        let reader = PowerPointReader(parts: try OfficeArchive.read(data))
        var deck = try reader.read()
        deck.warnings = reader.warnings
        try deck.validate()
        return (deck, reader.warnings)
    }
}

private enum PresentationError: LocalizedError {
    case invalid
    var errorDescription: String? { "The PowerPoint presentation is missing a slide or a required relationship." }
}

struct PowerPointPart {
    let xml: OfficeXML
    let links: [String: (type: String, target: String)]

    func target(_ type: String, id: String? = nil) -> String? {
        if let id { return links[id]?.type == type ? links[id]?.target : nil }
        return links.values.first { $0.type == type }?.target
    }
}

/// Apply the coordinate mapping of nested DrawingML groups to their members.
private struct GroupSpace {
    var x = 0.0, y = 0.0, scaleX = 1.0, scaleY = 1.0

    func nested(_ transform: OfficeXML) -> GroupSpace {
        let local = transform[ppt: "chExt"], size = transform[ppt: "ext"]
        guard let width = local?.points("cx"), width > 0, let height = local?.points("cy"), height > 0,
              let w = size?.points("cx"), let h = size?.points("cy") else { return self }
        let sx = scaleX * w / width, sy = scaleY * h / height
        let off = transform[ppt: "off"], origin = transform[ppt: "chOff"]
        return GroupSpace(
            x: x + scaleX * (off?.points("x") ?? 0) - sx * (origin?.points("x") ?? 0),
            y: y + scaleY * (off?.points("y") ?? 0) - sy * (origin?.points("y") ?? 0),
            scaleX: sx, scaleY: sy)
    }

    /// The children are now in slide coordinates. Rotate their centers
    /// about the group's center and their local axes by the same angle.
    /// Working inside out includes nested groups and flattened tables.
    func orient(_ transform: OfficeXML, members: inout [SlideElement], from start: Int) {
        let angle = ((transform.number("rot") ?? 0) / 60_000).remainder(dividingBy: 360)
        let flipX = transform.flag("flipH") == true, flipY = transform.flag("flipV") == true
        guard angle != 0 || flipX || flipY,
              let off = transform[ppt: "off"], let size = transform[ppt: "ext"],
              let left = off.points("x"), let top = off.points("y"),
              let width = size.points("cx"), let height = size.points("cy") else { return }
        let cx = x + scaleX * (left + width / 2), cy = y + scaleY * (top + height / 2)
        let radians = angle * .pi / 180
        let c = cos(radians), s = sin(radians)
        for i in start..<members.count {
            var item = members[i]
            let dx = (item.x + item.width / 2 - cx) * (flipX ? -1 : 1)
            let dy = (item.y + item.height / 2 - cy) * (flipY ? -1 : 1)
            // Keep the frame on the integer EMU grid for the next save.
            item.x = ((cx + c * dx - s * dy - item.width / 2) * 12_700).rounded() / 12_700
            item.y = ((cy + s * dx + c * dy - item.height / 2) * 12_700).rounded() / 12_700
            if flipX != flipY {
                item.rotation = -item.rotation
                if item.kind == .line { item.rotation -= 360 * atan2(item.height, item.width) / .pi }
            } else if flipX {
                item.rotation += 180
            }
            let degrees = (item.rotation + angle).remainder(dividingBy: 360)
            item.rotation = (degrees * 60_000).rounded() / 60_000
            members[i] = item
        }
    }

}

private extension OfficeXML {
    var placeholder: OfficeXML? {
        children.first { $0.name.hasPrefix("nv") }?[ppt: "nvPr"]?[ppt: "ph"]
    }

    func placeholders(by attribute: String) -> [String: OfficeXML] {
        var found = [String: OfficeXML]()
        for shape in self[ppt: "cSld"]?[ppt: "spTree"]?.children ?? [] {
            guard let marker = shape.placeholder else { continue }
            let key = marker.attributes[attribute] ?? (attribute == "idx" ? "0" : "obj")
            if found[key] == nil { found[key] = shape }
        }
        return found
    }
}

final class PowerPointReader {
    private typealias Part = PowerPointPart
    private let parts: [String: Data]
    private var shared: [String: Part] = [:]
    private var styles: [String?: SlideStyle] = [:]
    private var decorations: [String?: [SlideElement]] = [:]
    private var noteBodies: [String: String] = [:]
    private var checkedPictures: [String: Bool] = [:]
    private var remainingObjects = Deck.totalElementLimit
    private var remainingText = Deck.textLimit
    private var remainingRuns = Deck.runLimit
    private var remainingImages = Deck.pictureBudget
    private var pictures = Set<Data>()
    private(set) var warnings: [String] = []
    private(set) var slideNumbers = [String: Int]()
    private var defaults: OfficeXML?
    private(set) var tableStyles = [String: OfficeXML]()
    var theme = PowerPointTheme()

    init(parts: [String: Data]) { self.parts = parts }

    func warn(_ text: String) {
        if !warnings.contains(text) { warnings.append(text) }
    }

    private func relationships(_ owner: String) throws -> [String: (String, String)] {
        var path = owner.split(separator: "/").map(String.init)
        let file = path.popLast() ?? ""
        let name = (path + ["_rels", file + ".rels"]).joined(separator: "/")
        guard let bytes = parts[name] else { return [:] }
        let xml = try OfficeXML.parse(bytes)
        guard xml.name == "Relationships" else { throw PresentationError.invalid }
        var result: [String: (String, String)] = [:]
        var ids = Set<String>()
        for node in xml.children where node.name == "Relationship" {
            guard let id = node.attributes["Id"], ids.insert(id).inserted,
                  let type = node.attributes["Type"]?.split(separator: "/").last,
                  let target = node.attributes["Target"] else { throw PresentationError.invalid }
            if node.attributes["TargetMode"]?.lowercased() == "external" {
                // Passive metadata only. Never feed an external target to
                // the package resolver, even if it resembles a part name.
                if node.attributes["TargetMode"] == "External",
                   OfficeLink.relationship(node.attributes["Type"], is: "hyperlink"),
                   OfficeLink(target)?.isExternal == true {
                    result[id] = ("hyperlink", target)
                } else {
                    warn("External links and linked media outside supported text links were omitted.")
                }
                continue
            }
            switch type {
            case "slide":
                guard OfficeLink.relationship(node.attributes["Type"], is: "slide"),
                      (node.attributes["TargetMode"] ?? "Internal") == "Internal",
                      let path = try? OfficeArchive.resolve(target, relativeTo: owner) else {
                    warn("Unsafe or unsupported slide destinations were omitted.")
                    continue
                }
                result[id] = ("slide", path)
            case "officeDocument", "slideLayout", "slideMaster", "theme", "notesSlide", "notesMaster",
                 "image", "tableStyles":
                result[id] = (String(type), try OfficeArchive.resolve(target, relativeTo: owner))
            case "comments", "vbaProject", "audio", "video", "oleObject", "media":
                warn("Comments, macros, audio, video and embedded objects are not imported.")
            case "hyperlink":
                warn("Internal links and slide jumps were omitted.")
            default: break
            }
        }
        return result
    }

    private func part(_ name: String, expected: String) throws -> Part {
        guard let bytes = parts[name] else { throw PresentationError.invalid }
        let xml = try OfficeXML.parse(bytes)
        guard xml.name == expected else { throw PresentationError.invalid }
        return try Part(xml: xml, links: relationships(name))
    }

    private func supporting(_ name: String?, _ expected: String) throws -> Part? {
        guard let name else { return nil }
        if let found = shared[name], found.xml.name == expected { return found }
        guard parts[name] != nil else {
            warn("Missing layout, master, theme or notes parts were skipped.")
            return nil
        }
        let loaded = try part(name, expected: expected)
        shared[name] = loaded
        return loaded
    }

    func read() throws -> Deck {
        guard let root = try relationships("").values.first(where: { $0.0 == "officeDocument" })?.1
        else { throw PresentationError.invalid }
        let main = try part(root, expected: "presentation")
        guard let listing = main.xml[ppt: "sldIdLst"] else { throw PresentationError.invalid }
        let ids = listing.children.filter { $0.name == "sldId" }
        guard (1...Deck.slideLimit).contains(ids.count) else { throw DeckFailure.slideCount }
        let size = main.xml[ppt: "sldSz"]
        var deck = Deck(width: size?.points("cx") ?? 720, height: size?.points("cy") ?? 540, slides: [])
        defaults = main.xml[ppt: "defaultTextStyle"]
        if let path = main.target("tableStyles") {
            if let styles = try? part(path, expected: "tblStyleLst").xml {
                for style in styles.children where style.name == "tblStyle" {
                    if let id = style.attributes["styleId"] { tableStyles[id] = style }
                }
            } else {
                warn("Missing or unreadable table styles were replaced with defaults.")
            }
        }
        let defaultMaster = main.target("slideMaster")
        let defaultTheme = main.target("theme")
        // Resolve jumps against the presentation order, which can differ
        // from slide part names. Forward references are common.
        var paths = [String]()
        for id in ids {
            guard let ref = id.relation("id"), let name = main.target("slide", id: ref),
                  slideNumbers[name] == nil else { throw PresentationError.invalid }
            paths.append(name)
            slideNumbers[name] = paths.count
        }
        for name in paths {
            let slide = try part(name, expected: "sld")
            let layoutPath = slide.target("slideLayout")
            let style: SlideStyle
            if let cached = styles[layoutPath] {
                style = cached
            } else {
                let layout = try supporting(layoutPath, "sldLayout")
                let master = try supporting(layout?.target("slideMaster") ?? defaultMaster, "sldMaster")
                let palette = try supporting(master?.target("theme") ?? defaultTheme, "theme")
                style = SlideStyle(layout: layout, master: master, defaults: defaults, palette: palette)
                styles[layoutPath] = style
            }
            theme = style.theme
            theme.applyColors(slide.xml)
            if style.hasTransitions || slide.xml[ppt: "transition"] != nil || slide.xml[ppt: "timing"] != nil {
                warn("Animations and transitions were omitted.")
            }
            if slide.xml.flag("show") == false { warn("Hidden slides are shown in the imported deck.") }
            let notes = try notesText(slide.target("notesSlide"))
            try charge(notes)
            var output = Slide(notes: notes)
            try background(slide: slide, style: style, deck: deck, to: &output)
            if slide.xml.flag("showMasterSp") != false {
                let cacheable = slide.xml[ppt: "clrMapOvr"]?[ppt: "overrideClrMapping"] == nil
                if cacheable, let artwork = decorations[layoutPath] {
                    for item in artwork { try add(item, to: &output) }
                } else {
                    let start = output.elements.count
                    for layer in style.decorations {
                        if let tree = layer.xml[ppt: "cSld"]?[ppt: "spTree"] {
                            try append(tree, space: GroupSpace(), part: layer, style: style, to: &output)
                        }
                    }
                    if output.elements.count > start {
                        warn("Master and layout artwork became editable objects on each slide.")
                    }
                    if cacheable { decorations[layoutPath] = Array(output.elements.dropFirst(start)) }
                }
            }
            guard let tree = slide.xml[ppt: "cSld"]?[ppt: "spTree"] else { throw PresentationError.invalid }
            try append(tree, space: GroupSpace(), part: slide, style: style, to: &output)
            deck.slides.append(output)
        }
        return deck
    }

    private func notesText(_ path: String?) throws -> String {
        guard let path else { return "" }
        if let notes = noteBodies[path] { return notes }
        guard parts[path] != nil else {
            warn("Missing layout, master, theme or notes parts were skipped.")
            return ""
        }
        let notes = try part(path, expected: "notes")
        let master = try supporting(notes.target("notesMaster"), "notesMaster")?.xml
        let template = master?.placeholders(by: "type")["body"]?[ppt: "txBody"]?[ppt: "lstStyle"]
        var bodies = [String]()
        for shape in notes.xml[ppt: "cSld"]?[ppt: "spTree"]?.children ?? [] {
            guard shape.name == "sp" else {
                if ["pic", "grpSp", "graphicFrame", "AlternateContent"].contains(shape.name) {
                    warn("Pictures and graphics in speaker notes were omitted.")
                }
                continue
            }
            let kind = shape.placeholder?.attributes["type"]
            guard kind == nil || kind == "body", let body = shape[ppt: "txBody"] else { continue }
            let sources = [body[ppt: "lstStyle"], template, master?[ppt: "notesStyle"]].compactMap { $0 }
            var defaults: [Int: [OfficeXML]] = [:]
            var list = PowerPointList()
            let text = body.children.filter { $0.name == "p" }.map { paragraph in
                let properties = paragraph[ppt: "pPr"]
                let level = properties?.presentationLevel ?? 0
                if defaults[level] == nil {
                    defaults[level] = sources.flatMap { [$0[ppt: "lvl\(level + 1)pPr"], $0[ppt: "defPPr"]].compactMap { $0 } }
                }
                let levels = [properties].compactMap { $0 } + (defaults[level] ?? [])
                if paragraph.children.contains(where: {
                    $0[ppt: "rPr"]?[ppt: "hlinkClick"] != nil || $0[ppt: "rPr"]?[ppt: "hlinkMouseOver"] != nil
                }) {
                    warn("Speaker note links were converted to plain text.")
                }
                if paragraph.children.contains(where: { item in
                    guard let props = item[ppt: "rPr"] else { return item.name == "fld" }
                    return !props.children.isEmpty || ["b", "i", "u", "strike", "sz", "baseline"].contains {
                        props.attributes[$0] != nil
                    }
                }) {
                    warn("Formatting and fields in speaker notes became plain text.")
                }
                return list.prefix(paragraph, level: level, levels: levels, warn: warn)
                    + paragraph.paragraphText
            }
            bodies.append(text.joined(separator: "\n"))
        }
        let value = bodies.joined(separator: "\n")
        noteBodies[path] = value
        return value
    }

    private func picture(_ path: String) -> Data? {
        guard let bytes = parts[path] else { return nil }
        if checkedPictures[path] == nil {
            checkedPictures[path] = (try? SlideElement.imageSize(bytes)) != nil
        }
        return checkedPictures[path] == true ? bytes : nil
    }

    /// Recognize vector artwork from metadata only. Never parse or render the SVG payload.
    private func includesSVG(_ node: OfficeXML, part: Part) -> Bool {
        if node.name == "svgBlip" { return true }
        if node.name == "blip", let id = node.relation("embed"),
           let path = part.target("image", id: id)?.lowercased(),
           path.hasSuffix(".svg") || path.hasSuffix(".svgz") { return true }
        return node.children.contains { includesSVG($0, part: part) }
    }

    private func image(_ fill: OfficeXML?, part: Part) -> Data? {
        let svg = fill.map { includesSVG($0, part: part) } ?? false
        let blip = fill?[ppt: "blip"] ?? fill?[ppt: "AlternateContent"]?[ppt: "Fallback"]?[ppt: "blip"]
        guard let id = blip?.relation("embed"),
              let path = part.target("image", id: id), let data = picture(path) else {
            warn(svg ? "SVG artwork without a usable PNG or JPEG preview was omitted."
                 : "Missing or unsupported pictures were omitted. Use PNG or JPEG up to 4 MiB and 16 megapixels.")
            return nil
        }
        if svg { warn("SVG artwork uses its embedded raster preview. The vector original is not preserved.") }
        if fill?[ppt: "srcRect"]?.attributes.values.contains(where: { $0 != "0" }) == true || fill?[ppt: "tile"] != nil {
            warn("Cropped or tiled pictures were expanded to their original image.")
        }
        if blip?.children.contains(where: { $0.name != "extLst" }) == true {
            warn("Picture color and transparency effects were omitted.")
        }
        return data
    }

    private func background(slide: Part, style: SlideStyle, deck: Deck, to output: inout Slide) throws {
        output.background = theme["bg1"] ?? 0xFFFFFF
        for layer in [slide] + style.layers {
            guard let bg = layer.xml[ppt: "cSld"]?[ppt: "bg"] else { continue }
            let reference = bg[ppt: "bgRef"]
            let props = bg[ppt: "bgPr"]
            let fill = props?.children.first { $0.name.hasSuffix("Fill") } ?? reference.flatMap(theme.fill)
            if let fill, fill.name == "blipFill" {
                if let data = image(fill, part: props == nil ? style.palette ?? layer : layer) {
                    try add(.init(kind: .image, x: 0, y: 0, width: deck.width, height: deck.height, image: data), to: &output)
                    warn("Picture backgrounds became full-slide image objects.")
                }
            } else if let rgb = backgroundColor(fill, reference: reference) {
                output.background = rgb
            } else if fill?.name != "noFill" {
                warn("The slide background was simplified to a solid color.")
            }
            return
        }
    }

    private func charge(_ value: String) throws {
        guard value.utf8.count <= remainingText else { throw DeckFailure.text }
        remainingText -= value.utf8.count
    }

    /// Imported and reused objects consume the same per-slide and document budgets.
    func add(_ element: SlideElement, to slide: inout Slide) throws {
        guard remainingObjects > 0, slide.elements.count < Deck.elementLimit else { throw DeckFailure.elements }
        var item = element
        if let image = item.image {
            let result = pictures.insert(image)
            if result.inserted {
                guard image.count <= remainingImages else { throw DeckFailure.imageBudget }
                remainingImages -= image.count
            } else {
                // An identical logo may have a different part name on every slide.
                item.image = result.memberAfterInsert
            }
        }
        if let font = element.font { try charge(font) }
        guard element.runs.count <= remainingRuns else { throw DeckFailure.text }
        remainingRuns -= element.runs.count
        if element.runs.isEmpty { try charge(element.text) }
        for run in element.runs {
            try charge(run.text)
            if let font = run.font { try charge(font) }
            if let link = run.link { try charge(link) }
        }
        slide.elements.append(item)
        remainingObjects -= 1
    }

    private func append(_ tree: OfficeXML, space: GroupSpace, part: Part, style: SlideStyle, to slide: inout Slide) throws {
        for node in tree.children {
            if part.xml.name != "sld" && node.placeholder != nil { continue }
            let metadata = node.children.first(where: { $0.name.hasPrefix("nv") })?[ppt: "cNvPr"]
            if metadata?.flag("hidden") == true { continue }
            if metadata?[ppt: "hlinkClick"] != nil || metadata?[ppt: "hlinkHover"] != nil {
                warn("Links and actions on slide objects were omitted.")
            }
            switch node.name {
            case "nvGrpSpPr", "grpSpPr", "extLst": continue
            case "AlternateContent":
                // Choice requires a namespace-specific feature. Use exactly one
                // compatibility branch, even when Choice also has a preview.
                let svg = includesSVG(node, part: part)
                let previous = slide.elements.count
                if let fallback = node[ppt: "Fallback"] {
                    try append(fallback, space: space, part: part, style: style, to: &slide)
                }
                if slide.elements.count > previous {
                    warn(svg ? "SVG artwork uses its compatibility fallback. The vector original is not preserved."
                         : "Alternate content was replaced by its compatibility fallback.")
                } else {
                    warn(svg ? "SVG artwork without a usable PNG or JPEG preview was omitted."
                         : "Alternate content without a supported fallback was omitted.")
                }
                continue
            case "grpSp":
                warn("Grouped objects were separated. Reflections and effects may differ.")
                let transform = node[ppt: "grpSpPr"]?[ppt: "xfrm"]
                let start = slide.elements.count
                try append(node, space: transform.map(space.nested) ?? space, part: part, style: style, to: &slide)
                if let transform { space.orient(transform, members: &slide.elements, from: start) }
                continue
            case "sp", "pic", "cxnSp": break
            case "graphicFrame":
                if let table = node[ppt: "graphic"]?[ppt: "graphicData"]?[ppt: "tbl"] {
                    try appendTable(table, part: part, transform: node[ppt: "xfrm"], origin: (space.x, space.y),
                                    scale: (space.scaleX, space.scaleY), to: &slide)
                } else {
                    warn("Charts, diagrams and other unsupported graphics were omitted.")
                }
                continue
            default:
                warn("Unsupported slide objects were omitted.")
                continue
            }
            guard remainingObjects > 0, slide.elements.count < Deck.elementLimit else { throw DeckFailure.elements }
            let sources = style.sources(for: node)
            let props = sources.compactMap { $0[ppt: "spPr"] }
            let hasText = node[ppt: "txBody"]?.children.contains { paragraph in
                paragraph.children.contains { $0[ppt: "t"]?.text.isEmpty == false }
            } == true
            let kind = objectKind(node, props: props, hasText: hasText)
            let transforms = props.compactMap { $0[ppt: "xfrm"] }
            guard let off = transforms.lazy.compactMap({ $0[ppt: "off"] }).first,
                  let size = transforms.lazy.compactMap({ $0[ppt: "ext"] }).first,
                  let x = off.points("x"), let y = off.points("y"),
                  let width = size.points("cx"), let height = size.points("cy"),
                  kind == .line ? width + height > 0 : width > 0 && height > 0 else {
                if node.placeholder == nil || hasText || kind == .image {
                    warn("Objects without usable position or size were omitted.")
                }
                continue
            }
            let rotation = (transforms.first?.number("rot") ?? 0) / 60_000
            var element = SlideElement(kind: kind, x: space.x + x * space.scaleX, y: space.y + y * space.scaleY,
                width: width * space.scaleX, height: height * space.scaleY, rotation: rotation)
            let flipX = transforms.first?.flag("flipH") == true, flipY = transforms.first?.flag("flipV") == true
            if kind == .line {
                if flipX != flipY { element.rotation -= 360 * atan2(element.height, element.width) / .pi }
            } else if flipX || flipY {
                warn("Mirrored objects were imported without reflection.")
            }
            if kind == .image {
                guard let data = image(node[ppt: "blipFill"], part: part) else { continue }
                element.image = data
            }
            try format(&element, part: part, props: props, sources: sources, style: style,
                       scaleX: space.scaleX, scaleY: space.scaleY)
            if let fill = node[ppt: "spPr"]?[ppt: "blipFill"], let data = image(fill, part: part) {
                warn("Shape picture fills became separate rectangular image objects.")
                try add(.init(kind: .image, x: element.x, y: element.y, width: element.width, height: element.height,
                              rotation: element.rotation, image: data), to: &slide)
                if element.text.isEmpty && element.stroke == nil { continue }
            }
            try add(element, to: &slide)
        }
    }

    private func objectKind(_ node: OfficeXML, props: [OfficeXML], hasText: Bool) -> SlideElement.Kind {
        if node.name == "pic" { return .image }
        let preset = props.lazy.compactMap { $0[ppt: "prstGeom"]?.attributes["prst"] }.first
        if preset == "line" || preset == "straightConnector1" { return .line }
        if node.name == "cxnSp" {
            warn("Bent and curved connectors were simplified to straight lines.")
            return .line
        }
        let textBox = node[ppt: "nvSpPr"]?[ppt: "cNvSpPr"]?.flag("txBox")
        if textBox == true || node.placeholder != nil {
            return .text
        }
        if preset == "ellipse" { return .ellipse }
        if preset == "rect" {
            if textBox == nil, hasText, props.first?[ppt: "noFill"] != nil, props.first?[ppt: "ln"]?[ppt: "noFill"] != nil {
                return .text
            }
            return .rectangle
        }
        if preset != nil || props.first?[ppt: "custGeom"] != nil {
            warn("Unsupported shape outlines were replaced with rectangles.")
        }
        return hasText && preset == nil ? .text : .rectangle
    }
}

struct SlideStyle {
    private let layoutShapes: [String: OfficeXML]
    private let masterShapes: [String: OfficeXML]
    let layers: [PowerPointPart]
    let decorations: [PowerPointPart]
    let palette: PowerPointPart?
    let theme: PowerPointTheme
    let hasTransitions: Bool
    let styles: OfficeXML?
    let defaults: OfficeXML?

    init(layout: PowerPointPart?, master: PowerPointPart?, defaults: OfficeXML?, palette: PowerPointPart?) {
        layers = [layout, master].compactMap { $0 }
        decorations = [layout?.xml.flag("showMasterSp") == false ? nil : master, layout].compactMap { $0 }
        self.palette = palette
        theme = PowerPointTheme(palette?.xml, layers: layers.map(\.xml))
        hasTransitions = layers.contains { $0.xml[ppt: "transition"] != nil || $0.xml[ppt: "timing"] != nil }
        layoutShapes = layout?.xml.placeholders(by: "idx") ?? [:]
        masterShapes = master?.xml.placeholders(by: "type") ?? [:]
        styles = master?.xml[ppt: "txStyles"]
        self.defaults = defaults
    }

    func sources(for shape: OfficeXML) -> [OfficeXML] {
        guard let marker = shape.placeholder else { return [shape] }
        let index = marker.attributes["idx"] ?? "0"
        let layout = layoutShapes[index]
        let type = marker.attributes["type"] ?? layout?.placeholder?.attributes["type"] ?? "obj"
        let base = switch type {
        case "ctrTitle", "title": "title"
        case "dt", "ftr", "hdr", "sldNum": type
        default: "body"
        }
        let master = masterShapes[base]
        return [shape, layout, master].compactMap { $0 }
    }
}
