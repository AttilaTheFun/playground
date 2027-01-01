import Foundation

/// A presentation in points. Slide coordinates start at the top left.
public struct Deck: Equatable, Sendable {
    public var width: Double
    public var height: Double
    public var slides: [Slide]
    /// Import details travel with the source so later exports can disclose losses.
    public var warnings: [String]

    public init(width: Double = 960, height: Double = 540, slides: [Slide] = [Slide()], warnings: [String] = []) {
        self.width = width
        self.height = height
        self.slides = slides
        self.warnings = warnings
    }
}

/// Elements paint from back to front. Colors are 24-bit RGB.
public struct Slide: Equatable, Sendable {
    public var background: UInt32
    public var elements: [SlideElement]
    public var notes: String

    public init(background: UInt32 = 0xFFFFFF, elements: [SlideElement] = [], notes: String = "") {
        self.background = background
        self.elements = elements
        self.notes = notes
    }
}

public struct SlideElement: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable { case text, rectangle, ellipse, line, image }
    public enum Alignment: String, Sendable, CaseIterable { case left, center, right }
    public enum VerticalAlignment: String, Sendable, CaseIterable { case top, center, bottom }

    /// Point distances from the edges of the object's unrotated frame.
    public struct TextInsets: Equatable, Sendable {
        public var left: Double
        public var top: Double
        public var right: Double
        public var bottom: Double

        public init(left: Double = 0, top: Double = 0, right: Double = 0, bottom: Double = 0) {
            self.left = left
            self.top = top
            self.right = right
            self.bottom = bottom
        }

        var isValid: Bool {
            [left, top, right, bottom].allSatisfy { (0...65_536).contains($0) }
        }
    }

    public var kind: Kind
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// Clockwise degrees about the center of this element.
    public var rotation: Double
    private var plainText: String
    /// Setting plain text replaces any mixed formatting. Editing a run
    /// directly keeps the other runs and their styling intact.
    public var text: String {
        get { runs.isEmpty ? plainText : runs.map(\.text).joined() }
        set { runs = []; plainText = newValue }
    }
    public var runs: [TextRun] {
        didSet { if !runs.isEmpty { plainText = "" } }
    }
    public var font: String?
    public var underline: Bool
    public var strike: Bool
    public var fontSize: Double
    public var bold: Bool
    public var italic: Bool
    public var alignment: Alignment
    public var verticalAlignment: VerticalAlignment
    public var color: UInt32
    public var fill: UInt32?
    /// From transparent (0) to opaque (1). Text and stroke remain independent.
    public var fillOpacity: Double
    public var textInsets: TextInsets
    /// Resizing can temporarily leave no space for text. Keep the margins
    /// so growing the object restores the original layout.
    public var textWidth: Double { max(0, width - textInsets.left - textInsets.right) }
    public var textHeight: Double { max(0, height - textInsets.top - textInsets.bottom) }
    public var stroke: UInt32?
    public var strokeWidth: Double
    /// Original PNG or JPEG data. Kept intact through source edits.
    public var image: Data?
    /// A package-relative path. When set, only the path is written to Swift.
    public var resource: String?

    public init(kind: Kind, x: Double, y: Double, width: Double, height: Double,
                rotation: Double = 0, text: String = "", fontSize: Double = 24,
                bold: Bool = false, italic: Bool = false, alignment: Alignment = .left,
                verticalAlignment: VerticalAlignment? = nil,
                color: UInt32 = 0x1D2535, fill: UInt32? = nil, stroke: UInt32? = nil,
                strokeWidth: Double = 1, image: Data? = nil,
                font: String? = nil, underline: Bool = false, strike: Bool = false, runs: [TextRun] = [],
                resource: String? = nil, fillOpacity: Double = 1, textInsets: TextInsets = .init()) {
        self.kind = kind
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.rotation = rotation
        self.plainText = runs.isEmpty ? text : ""
        self.runs = runs
        self.font = font
        self.underline = underline
        self.strike = strike
        self.fontSize = fontSize
        self.bold = bold
        self.italic = italic
        self.alignment = alignment
        self.verticalAlignment = verticalAlignment ?? (kind == .text ? .top : .center)
        self.color = color
        self.fill = fill
        self.fillOpacity = fillOpacity
        self.textInsets = textInsets
        self.stroke = stroke
        self.strokeWidth = strokeWidth
        self.image = image
        self.resource = resource
    }
}

public enum DeckFailure: LocalizedError, Equatable {
    case size, slideCount, elements, warningCount, text, color, image, imageBudget, source, tooLarge, selection

    public var errorDescription: String? {
        switch self {
        case .selection: "The selection changed. Select the slide or object again."
        case .size: "Check the slide size, font size, text margins and object positions."
        case .slideCount: "Keep between 1 and 200 slides in the presentation."
        case .elements: "Use at most 256 objects per slide and 2,048 in the presentation."
        case .warningCount: "A deck can keep up to 256 import warnings. Try opening the slides in a separate deck."
        case .text: "Use up to 512 KiB of text and speaker notes without control characters."
        case .color: "Use six-digit RGB colors and fill opacity from 0 to 1."
        case .image: "Choose a PNG or JPEG up to 4 MiB and 16 megapixels."
        case .imageBudget: "Use up to 12 MiB of distinct pictures across the presentation."
        case .source: "Open a Deck expression containing only slide, text, shape and image values."
        case .tooLarge: "This presentation is too large to save as Swift. Try fewer slides or smaller pictures."
        }
    }
}

public extension Deck {
    static let slideLimit = 200
    static let elementLimit = 256
    static let totalElementLimit = 2048
    static let textLimit = 512 * 1024
    static let runLimit = 16_384
    static let pictureLimit = 4 * 1024 * 1024
    static let pictureBudget = 12 * 1024 * 1024
    static let sourceLimit = 8 * 1024 * 1024

    func validate() throws {
        guard (1...4032).contains(width), (1...4032).contains(height) else { throw DeckFailure.size }
        guard (1...Self.slideLimit).contains(slides.count) else { throw DeckFailure.slideCount }
        var objects = Self.totalElementLimit, text = Self.textLimit, images = Self.pictureBudget
        var checked = Set<Data>()
        func checkText(_ value: String) throws {
            guard value.utf8.count <= text,
                  value.unicodeScalars.allSatisfy({
                      $0.value == 9 || $0.value == 10 || $0.value == 13 ||
                      ($0.value >= 32 && $0.value != 0xFFFE && $0.value != 0xFFFF)
                  }) else { throw DeckFailure.text }
            text -= value.utf8.count
        }
        guard warnings.count <= 256 else { throw DeckFailure.warningCount }
        for warning in warnings { try checkText(warning) }
        var runs = Self.runLimit
        for slide in slides {
            guard slide.background <= 0xFFFFFF else { throw DeckFailure.color }
            guard slide.elements.count <= min(objects, Self.elementLimit) else { throw DeckFailure.elements }
            objects -= slide.elements.count
            try checkText(slide.notes)
            for item in slide.elements {
                guard abs(item.x) <= 65_536, abs(item.y) <= 65_536,
                      (0...65_536).contains(item.width), (0...65_536).contains(item.height),
                      item.kind == .line ? item.width + item.height > 0 : item.width > 0 && item.height > 0,
                      (1...4000).contains(item.fontSize), abs(item.rotation) <= 3600,
                      (0...1584).contains(item.strokeWidth), item.textInsets.isValid else { throw DeckFailure.size }
                guard item.color <= 0xFFFFFF, item.fill ?? 0 <= 0xFFFFFF, item.stroke ?? 0 <= 0xFFFFFF,
                      (0...1).contains(item.fillOpacity) else { throw DeckFailure.color }
                guard item.runs.count <= runs, TextRun("", font: item.font).isValid else { throw DeckFailure.text }
                runs -= item.runs.count
                if let font = item.font { try checkText(font) }
                if item.runs.isEmpty {
                    try checkText(item.text)
                } else {
                    for run in item.runs {
                        guard run.isValid else { throw DeckFailure.text }
                        try checkText(run.text)
                        if let font = run.font { try checkText(font) }
                        if let link = run.link {
                            switch run.destination {
                            case .web, .email: break
                            case .slide(let number) where number <= slides.count: break
                            default: throw DeckFailure.text
                            }
                            try checkText(link)
                        }
                    }
                }
                if item.kind == .image {
                    if let resource = item.resource {
                        try OfficePictures.checkPath(resource)
                        if item.image == nil { continue }
                    }
                    guard let data = item.image else { throw DeckFailure.image }
                    if checked.insert(data).inserted {
                        _ = try SlideElement.imageSize(data)
                        guard data.count <= images else { throw DeckFailure.imageBudget }
                        images -= data.count
                    }
                } else if item.image != nil || item.resource != nil {
                    throw DeckFailure.image
                }
            }
        }
    }
}

public extension SlideElement {
    /// Check dimensions before allocating a preview. Image decoders still
    /// validate the compressed pixels when they render them.
    static func imageSize(_ data: Data) throws -> (width: Int, height: Int) {
        guard (24...Deck.pictureLimit).contains(data.count) else { throw DeckFailure.image }
        func byte(_ i: Int) -> Int { Int(data[data.startIndex + i]) }
        func short(_ i: Int) -> Int { byte(i) << 8 | byte(i + 1) }
        func size(_ width: Int, _ height: Int) throws -> (Int, Int) {
            guard (1...16_384).contains(width), (1...16_384).contains(height),
                  width * height <= 16_777_216 else { throw DeckFailure.image }
            return (width, height)
        }
        if data.starts(with: [137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82]) {
            guard short(16) == 0, short(20) == 0, data.count >= 45 else { throw DeckFailure.image }
            return try size(short(18), short(22))
        }
        if short(0) == 0xFFD8 {
            var cursor = 2
            while cursor + 4 <= data.count, byte(cursor) == 0xFF {
                let marker = byte(cursor + 1)
                if marker == 0xFF { cursor += 1; continue }
                let length = short(cursor + 2)
                guard length >= 2, length <= data.count - cursor - 2 else { break }
                if [0xC0, 0xC1, 0xC2].contains(marker), length >= 8 {
                    return try size(short(cursor + 7), short(cursor + 5))
                }
                if marker == 0xDA || marker == 0xD9 { break }
                cursor += 2 + length
            }
        }
        throw DeckFailure.image
    }
}
