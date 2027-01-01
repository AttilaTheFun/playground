import Foundation

public extension Deck {
    /// A deck is an ordinary Swift value. The visual editor accepts the
    /// literal form it writes and leaves other Swift declarations alone.
    func swiftSource() throws -> String {
        try validate()
        var source = """
        import ShakerEditor
        import ShakerMedia

        #Editor("Deck") {
            Deck(width: \(literal(width)), height: \(literal(height)), slides: [

        """
        for slide in slides {
            source += "        Slide(background: \(rgb(slide.background)), elements: [\n"
            for element in slide.elements {
                source += "            \(element.expression),\n"
                guard source.utf8.count <= Self.sourceLimit else { throw DeckFailure.tooLarge }
            }
            source += "        ]"
            if !slide.notes.isEmpty { source += ", notes: \(quoted(slide.notes))" }
            source += "),\n"
        }
        source += "    ]\(swiftWarnings(warnings)))\n}\n"
        guard source.utf8.count <= Self.sourceLimit else { throw DeckFailure.tooLarge }
        return source
    }

    init(swiftSource: String) throws {
        self = try RecipeReader.officeSource(swiftSource, editor: "Deck") { try $0.deck() }
    }
}

extension SlideElement {
    public static func picture(_ base64: String) -> Data? {
        guard base64.utf8.count <= ((Deck.pictureLimit + 2) / 3) * 4 else { return nil }
        return Data(base64Encoded: base64)
    }

    fileprivate var expression: String {
        var arguments = [
            "kind: .\(kind.rawValue)", "x: \(literal(x))", "y: \(literal(y))",
            "width: \(literal(width))", "height: \(literal(height))"
        ]
        if rotation != 0 { arguments.append("rotation: \(literal(rotation))") }
        if runs.isEmpty, !text.isEmpty { arguments.append("text: \(quoted(text))") }
        if fontSize != 24 { arguments.append("fontSize: \(literal(fontSize))") }
        if bold { arguments.append("bold: true") }
        if italic { arguments.append("italic: true") }
        if alignment != .left { arguments.append("alignment: .\(alignment.rawValue)") }
        if verticalAlignment != (kind == .text ? .top : .center) {
            arguments.append("verticalAlignment: .\(verticalAlignment.rawValue)")
        }
        if color != 0x1D2535 { arguments.append("color: \(rgb(color))") }
        if let fill { arguments.append("fill: \(rgb(fill))") }
        if let stroke { arguments.append("stroke: \(rgb(stroke))") }
        if strokeWidth != 1 { arguments.append("strokeWidth: \(literal(strokeWidth))") }
        if resource == nil, let image { arguments.append("image: SlideElement.picture(\"\(image.base64EncodedString())\")") }
        if let font { arguments.append("font: \(quoted(font))") }
        if underline { arguments.append("underline: true") }
        if strike { arguments.append("strike: true") }
        if !runs.isEmpty { arguments.append("runs: [" + runs.map(\.swiftExpression).joined(separator: ", ") + "]") }
        if let resource { arguments.append("resource: \(quoted(resource))") }
        if fillOpacity != 1 { arguments.append("fillOpacity: \(literal(fillOpacity))") }
        if textInsets != .init() {
            let inset = textInsets
            arguments.append("textInsets: .init(left: \(literal(inset.left)), top: \(literal(inset.top)), "
                + "right: \(literal(inset.right)), bottom: \(literal(inset.bottom)))")
        }
        return "SlideElement(" + arguments.joined(separator: ", ") + ")"
    }
}

extension RecipeReader {
    mutating func deck() throws -> Deck {
        try expect("{")
        try expect("Deck(")
        var model = Deck(slides: [])
        if take("width:") { model.width = try number(); try expect(",") }
        if take("height:") { model.height = try number(); try expect(",") }
        try expect("slides:")
        try expect("[")
        var remaining = Deck.totalElementLimit
        while !take("]") {
            guard model.slides.count < Deck.slideLimit else { throw DeckFailure.slideCount }
            model.slides.append(try readSlide(remaining: &remaining))
            if !take(",") { try expect("]"); break }
        }
        if take(",") { try expect("warnings:"); model.warnings = try officeWarnings() }
        try expect(")")
        try expect("}")
        try model.validate()
        return model
    }

    private mutating func readSlide(remaining: inout Int) throws -> Slide {
        try expect("Slide(")
        var slide = Slide()
        if take(")") { return slide }
        if take("background:") {
            slide.background = try officeColor()
            if take(")") { return slide }
            try expect(",")
        }
        if take("elements:") {
            try expect("[")
            while !take("]") {
                guard remaining > 0, slide.elements.count < Deck.elementLimit else { throw DeckFailure.elements }
                slide.elements.append(try deckElement())
                remaining -= 1
                if !take(",") { try expect("]"); break }
            }
            if take(")") { return slide }
            try expect(",")
        }
        try expect("notes:")
        slide.notes = try officeString()
        try expect(")")
        return slide
    }

    private mutating func deckElement() throws -> SlideElement {
        try expect("SlideElement(")
        try expect("kind:")
        try expect(".")
        guard let kind = SlideElement.Kind.allCases.first(where: { take($0.rawValue) }) else { throw DeckFailure.source }
        try expect(",")
        try expect("x:")
        let x: Double = try number()
        try expect(",")
        try expect("y:")
        let y: Double = try number()
        try expect(",")
        try expect("width:")
        let width: Double = try number()
        try expect(",")
        try expect("height:")
        let height: Double = try number()
        var value = SlideElement(kind: kind, x: x, y: y, width: width, height: height)
        // Swift initializers accept each labeled argument once and in order.
        let fields = ["rotation:", "text:", "fontSize:", "bold:", "italic:", "alignment:",
                      "verticalAlignment:", "color:", "fill:", "stroke:", "strokeWidth:", "image:",
                      "font:", "underline:", "strike:", "runs:", "resource:", "fillOpacity:", "textInsets:"]
        var hasText = false
        var remaining = fields[...]
        while take(",") {
            guard let i = remaining.firstIndex(where: { take($0) }) else { throw DeckFailure.source }
            remaining = remaining[(i + 1)...]
            switch fields[i] {
            case "rotation:": value.rotation = try number()
            case "text:": hasText = true; value.text = try officeString()
            case "fontSize:": value.fontSize = try number()
            case "bold:": value.bold = try officeBool()
            case "italic:": value.italic = try officeBool()
            case "alignment:":
                try expect(".")
                guard let alignment = SlideElement.Alignment.allCases.first(where: { take($0.rawValue) })
                else { throw DeckFailure.source }
                value.alignment = alignment
            case "verticalAlignment:":
                try expect(".")
                guard let alignment = SlideElement.VerticalAlignment.allCases.first(where: { take($0.rawValue) })
                else { throw DeckFailure.source }
                value.verticalAlignment = alignment
            case "color:": value.color = try officeColor()
            case "fill:": value.fill = take("nil") ? nil : try officeColor()
            case "stroke:": value.stroke = take("nil") ? nil : try officeColor()
            case "strokeWidth:": value.strokeWidth = try number()
            case "image:":
                if !take("nil") {
                    try expect("SlideElement.picture(")
                    let raw = try blob(limit: ((Deck.pictureLimit + 2) / 3) * 4)
                    guard let data = SlideElement.picture(raw) else { throw DeckFailure.image }
                    value.image = data
                    try expect(")")
                }
            case "font:": value.font = try officeString(limit: 256)
            case "underline:": value.underline = try officeBool()
            case "strike:": value.strike = try officeBool()
            case "runs:":
                guard !hasText else { throw DeckFailure.source }
                value.runs = try officeArray(limit: Deck.runLimit) { try $0.officeRun() }
            case "resource:":
                guard value.image == nil else { throw DeckFailure.source }
                value.resource = try officeString(limit: 2048)
            case "fillOpacity:": value.fillOpacity = try number()
            case "textInsets:": value.textInsets = try deckInsets()
            default: throw DeckFailure.source
            }
        }
        try expect(")")
        return value
    }

    private mutating func deckInsets() throws -> SlideElement.TextInsets {
        if !take(".init(") { try expect("SlideElement.TextInsets(") }
        var insets = SlideElement.TextInsets()
        if take(")") { return insets }
        let fields = ["left:", "top:", "right:", "bottom:"]
        var remaining = fields[...]
        repeat {
            guard let i = remaining.firstIndex(where: { take($0) }) else { throw DeckFailure.source }
            remaining = remaining[(i + 1)...]
            let value: Double = try number()
            switch i {
            case 0: insets.left = value
            case 1: insets.top = value
            case 2: insets.right = value
            default: insets.bottom = value
            }
        } while take(",")
        try expect(")")
        return insets
    }
}
