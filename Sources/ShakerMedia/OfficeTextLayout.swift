import Foundation

/// Shared line breaks and point positions for the editor and PDF. Coordinates
/// start at the top-left of the unrotated box. A single baseline is shared
/// by differently sized spans on the same line.
public struct OfficeTextLayout: Equatable, Sendable {
    public struct Span: Equatable, Sendable {
        public let run: TextRun
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double
        public let baseline: Double
    }

    struct Line: Equatable, Sendable {
        let spans: Range<Int>
        let height: Double
    }

    public private(set) var height = 0.0
    public private(set) var spans = [Span]()
    public private(set) var clipped = false
    private(set) var lines = [Line]()

    public init(_ box: SlideElement) {
        self.init(box, limit: box.textHeight)
    }

    /// The document paginator measures paragraphs before placing their lines.
    init(_ box: SlideElement, limit: Double) {
        let width = box.textWidth
        guard (1...4000).contains(box.fontSize), width > 0, box.width <= 65_536, box.textInsets.isValid,
              limit.isFinite, limit > 0, box.runs.count <= Deck.runLimit else {
            clipped = true
            return
        }
        let inputs = box.runs.isEmpty ? [TextRun(box.text)] : box.runs
        var budget = Deck.textLimit
        for run in inputs {
            guard run.isValid, run.text.utf8.count <= budget else { clipped = true; return }
            budget -= run.text.utf8.count
        }
        let styles = inputs.map { $0.resolved(in: box) }
        var line = OfficeLine(width: width)
        var pendingBreak = false
        var blankSize = box.fontSize
        func flush(_ items: [OfficeLine.Item]) {
            let first = spans.count
            let pointSize = items.map(\.size).max() ?? blankSize
            let baseline = box.textInsets.top + height + pointSize * 0.96
            let remaining = max(0, width - items.reduce(0) { $0 + $1.width })
            var x = box.alignment == .left ? 0 : box.alignment == .right ? remaining : remaining / 2
            x += box.textInsets.left
            var rest = items[...]
            while let item = rest.first {
                let group = rest.prefix { $0.style == item.style }
                var run = styles[item.style]
                var width = 0.0
                for unit in group {
                    run.text.unicodeScalars.append(unit.scalar)
                    width += unit.width
                }
                spans.append(Span(run: run, x: x, y: baseline - item.size * 0.96,
                                  width: width, height: item.size * 1.2, baseline: baseline))
                x += width
                rest = rest.dropFirst(group.count)
            }
            lines.append(Line(spans: first..<spans.count, height: pointSize * 1.2))
            height += pointSize * 1.2
        }
        text: for (index, input) in inputs.enumerated() {
            let style = styles[index], face = style.officeFace
            let size = style.size ?? box.fontSize
            blankSize = size
            for character in input.text {
                if character.isNewline {
                    if !line.skippingWhitespace { flush(line.items) }
                    line.reset()
                    pendingBreak = true
                    if height >= limit { clipped = true; break text }
                    continue
                }
                let normalized = character.unicodeScalars.count == 1 ? character
                    : Self.composed[character].map(Character.init) ?? character
                for scalar in normalized.unicodeScalars {
                    let actual: Unicode.Scalar = scalar == "\t" ? " " : scalar
                    let amount = Double(PDFGlyph(actual, face: face).advance) * size / 1000
                    let item = OfficeLine.Item(scalar: actual, style: index, size: size, width: amount)
                    for _ in 0..<(scalar == "\t" ? 4 : 1) {
                        if amount > width + 0.00001 { clipped = true }
                        line.append(item, flush: flush)
                        pendingBreak = false
                        if height >= limit && !line.items.isEmpty { clipped = true; break text }
                    }
                }
            }
        }
        if height < limit && (pendingBreak || !line.items.isEmpty || lines.isEmpty) { flush(line.items) }
        if height > limit + 0.00001 { clipped = true }
        let spare = max(0, limit - height)
        let offset: Double = switch box.verticalAlignment {
        case .top: 0
        case .center: spare / 2
        case .bottom: spare
        }
        guard offset > 0 else { return }
        for i in spans.indices {
            let span = spans[i]
            spans[i] = Span(run: span.run, x: span.x, y: span.y + offset, width: span.width,
                            height: span.height, baseline: span.baseline + offset)
        }
    }

    // Character equality handles canonical equivalence even on WASI.
    private static let composed: [Character: Unicode.Scalar] = {
        var result = [Character: Unicode.Scalar]()
        for value in Array(192...383) + Array(0x370...0x52F) + Array(0x1F00...0x1FFF) {
            if let scalar = Unicode.Scalar(value) { result[Character(scalar)] = scalar }
        }
        return result
    }()
}

private struct OfficeLine {
    struct Item {
        let scalar: Unicode.Scalar
        let style: Int
        let size: Double
        let width: Double
    }

    let width: Double
    var items = [Item]()
    var advance = 0.0
    var lastSpace: Int?
    var skippingWhitespace = false

    mutating func reset() { self = OfficeLine(width: width) }

    mutating func append(_ item: Item, flush: ([Item]) -> Void) {
        if item.scalar == " " && skippingWhitespace { return }
        if advance + item.width > width + 0.00001 && !items.isEmpty {
            if item.scalar != " ", let split = lastSpace, split > 0 {
                let word = Array(items[(split + 1)...])
                items.removeSubrange(split...)
                flush(items)
                reset()
                items = word
                advance = word.reduce(0) { $0 + $1.width }
            }
            if advance + item.width > width + 0.00001 && !items.isEmpty {
                flush(items)
                reset()
            }
            if item.scalar == " " {
                skippingWhitespace = true
                return
            }
        }
        skippingWhitespace = false
        if item.scalar == " " { lastSpace = items.count }
        items.append(item)
        advance += item.width
    }
}

extension TextRun {
    fileprivate func resolved(in box: SlideElement) -> TextRun {
        TextRun("", font: font ?? box.font, size: size ?? box.fontSize, bold: bold ?? box.bold,
                italic: italic ?? box.italic, underline: underline ?? (link != nil || box.underline),
                strike: strike ?? box.strike, color: color ?? (link == nil ? box.color : 0x135BA9),
                highlight: highlight, link: link)
    }

}
