public extension Deck {
    enum Layout: String, CaseIterable, Sendable {
        case title = "Title"
        case body = "Title and Body"
        case columns = "Two Columns"
        case statement = "Statement"
        case blank = "Blank"
    }

    /// A starting point made of the same editable objects that a user can insert.
    func slide(layout: Layout) -> Slide {
        let slide: Slide
        switch layout {
        case .title:
            slide = Self.cover(title: "Presentation title", kicker: "BY YOUR NAME", subtitle: "Add a subtitle")
        case .body:
            slide = Self.body(title: "Slide title", body: "Add your text here.", label: "SECTION")
        case .columns:
            slide = Self.columns(title: "Slide title", first: "First point", firstBody: "Add your text here.",
                                 second: "Second point", secondBody: "Add your text here.")
        case .statement:
            slide = Slide(background: Self.night, elements: [
                .init(kind: .ellipse, x: 64, y: 64, width: 34, height: 34, fill: Self.apricot),
                .init(kind: .text, x: 64, y: 180, width: 832, height: 220, text: "Make a statement.",
                      fontSize: 62, bold: true, color: Self.paper),
            ])
        case .blank: return Slide()
        }
        return fit(slide, fromWidth: 960, height: 540)
    }

    static var starter: Deck {
        var cover = cover(title: "Blue hour", kicker: "FIELD NOTES     /     PHOTOGRAPHY", subtitle: "Finding color after sunset")
        cover.notes = "Ask the audience what they notice first when the sun goes down."
        var light = body(title: "Watch the light",
                         body: "As daylight fades, warm windows begin to stand out against the blue sky.\n\nLook for a place where both colors meet.",
                         label: "01     /     COLOR")
        light.notes = "Compare a warm streetlamp with a patch of open sky."
        let plan = columns(title: "Try it tonight", first: "Before sunset",
                           firstBody: "Find a clear horizon.\nChoose one foreground detail and frame your shot.",
                           second: "After sunset",
                           secondBody: "Keep the frame still.\nTake one photo every few minutes as the sky changes.")
        return Deck(slides: [cover, light, plan])
    }

    private static let night: UInt32 = 0x112348
    private static let paper: UInt32 = 0xF8F6EF
    private static let blue: UInt32 = 0x3757BB
    private static let sky: UInt32 = 0xA8CEFF
    private static let apricot: UInt32 = 0xFFAE73

    private static func cover(title: String, kicker: String, subtitle: String) -> Slide {
        Slide(background: night, elements: [
            .init(kind: .rectangle, x: 584, y: 0, width: 376, height: 540, fill: blue),
            .init(kind: .ellipse, x: 655, y: 109, width: 232, height: 232, fill: apricot),
            .init(kind: .rectangle, x: 584, y: 273, width: 376, height: 267, fill: 0x1D3785),
            .init(kind: .rectangle, x: 584, y: 273, width: 376, height: 3, fill: sky),
            .init(kind: .rectangle, x: 693, y: 300, width: 156, height: 6, fill: apricot),
            .init(kind: .rectangle, x: 715, y: 327, width: 112, height: 5, fill: apricot),
            .init(kind: .rectangle, x: 742, y: 354, width: 58, height: 4, fill: apricot),
            .init(kind: .text, x: 54, y: 52, width: 492, height: 42, text: kicker,
                  fontSize: 16, bold: true, color: sky),
            .init(kind: .text, x: 51, y: 190, width: 505, height: 124, text: title,
                  fontSize: title.count > 14 ? 48 : 80, bold: true, color: paper),
            .init(kind: .text, x: 55, y: 321, width: 493, height: 106, text: subtitle,
                  fontSize: 29, color: sky),
            .init(kind: .rectangle, x: 55, y: 467, width: 60, height: 5, fill: apricot),
        ])
    }

    private static func body(title: String, body: String, label: String) -> Slide {
        Slide(background: paper, elements: [
            .init(kind: .text, x: 60, y: 52, width: 488, height: 42, text: label,
                  fontSize: 16, bold: true, color: blue),
            .init(kind: .text, x: 57, y: 128, width: 504, height: 82, text: title,
                  fontSize: 47, bold: true, color: night),
            .init(kind: .text, x: 60, y: 238, width: 446, height: 258, text: body,
                  fontSize: 26, color: night),
            .init(kind: .rectangle, x: 565, y: 54, width: 337, height: 432, fill: sky),
            .init(kind: .ellipse, x: 583, y: 120, width: 300, height: 300, fill: blue),
            .init(kind: .ellipse, x: 634, y: 171, width: 198, height: 198, fill: night),
            .init(kind: .ellipse, x: 684, y: 221, width: 98, height: 98, fill: apricot),
        ])
    }

    private static func columns(title: String, first: String, firstBody: String,
                                second: String, secondBody: String) -> Slide {
        var slide = Slide(background: night, elements: [
            .init(kind: .text, x: 60, y: 62, width: 840, height: 100, text: title,
                  fontSize: 55, bold: true, color: paper)
        ])
        for (index, column) in [(first, firstBody), (second, secondBody)].enumerated() {
            let x: Double = index == 0 ? 62 : 510
            slide.elements.append(.init(kind: .rectangle, x: x, y: 205, width: 380, height: 4,
                                        fill: index == 0 ? sky : apricot))
            slide.elements.append(.init(kind: .text, x: x, y: 244, width: 392, height: 58, text: column.0,
                                        fontSize: 31, bold: true, color: index == 0 ? sky : apricot))
            slide.elements.append(.init(kind: .text, x: x, y: 318, width: 376, height: 178, text: column.1,
                                        fontSize: 23, color: paper))
        }
        return slide
    }
}
