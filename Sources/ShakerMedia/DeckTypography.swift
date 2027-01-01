import Foundation

public extension SlideElement {
    /// One change to a text box or a range of its words. The remaining
    /// formatting, including any existing links, stays with the text.
    enum TextChange: Equatable, Sendable {
        case size(Double)
        case bold(Bool)
        case italic(Bool)
        case underline(Bool)
        case strike(Bool)
        case color(UInt32)
    }

    /// Resolve type controls for a whole box or the selected text. A toggle
    /// is on only if it applies to all of the selected runs.
    func textStyle(for selection: ArraySlice<TextRun>? = nil) -> TextRun {
        let spans = selection ?? runs[...]
        guard let first = spans.first else {
            return TextRun("", size: fontSize, bold: bold, italic: italic,
                           underline: underline, strike: strike, color: color)
        }
        return TextRun("", size: first.size ?? fontSize,
                       bold: spans.allSatisfy { $0.bold ?? bold },
                       italic: spans.allSatisfy { $0.italic ?? italic },
                       underline: spans.allSatisfy { $0.underline ?? ($0.link != nil || underline) },
                       strike: spans.allSatisfy { $0.strike ?? strike },
                       color: first.color ?? (first.link == nil ? color : 0x135BA9))
    }

    /// Updating the base alone would have no effect on an imported run
    /// carrying its own override. Remove only the superseded attribute.
    mutating func styleText(_ change: TextChange) {
        switch change {
        case .size(let value): fontSize = value
        case .bold(let value): bold = value
        case .italic(let value): italic = value
        case .underline(let value): underline = value
        case .strike(let value): strike = value
        case .color(let value): color = value
        }
        guard !runs.isEmpty else { return }
        runs = runs.map { run in
            var copy = run
            copy.style(change, inherit: true)
            return copy
        }
    }

    /// Shrink text inside this frame without moving other objects. Scale
    /// explicit run sizes along with the box default so mixed styles survive.
    /// Returns nil if even the minimum one-point size would be clipped.
    func fittingText() -> SlideElement? {
        if text.isEmpty || !OfficeTextLayout(self).clipped { return self }
        guard textWidth > 0, textHeight >= 1.2 else { return nil }
        var lower = 0.0, upper = 1.0
        var best: SlideElement?
        // Round to PowerPoint's hundredths of a point before measuring.
        // Bound the search even for text with many different font sizes.
        for step in 0...13 {
            let scale = step == 0 ? 0 : (lower + upper) / 2
            func scaled(_ value: Double) -> Double {
                max(1, (value * scale * 100).rounded() / 100)
            }
            var candidate = self
            candidate.fontSize = scaled(fontSize)
            candidate.runs = runs.map { run in
                var copy = run
                copy.size = run.size.map(scaled)
                return copy
            }
            if OfficeTextLayout(candidate).clipped {
                if step == 0 { return nil }
                upper = scale
            } else {
                lower = scale
                best = candidate
            }
        }
        return best
    }

    /// A search result on one text revision. Search and navigation alone
    /// never split the saved source. The first format edit creates the runs.
    struct Words: Sendable {
        public private(set) var element: SlideElement
        public let range: Range<Int>
        public let end: Int
        private var segments: [TextRun]

        public init?(_ phrase: String, in element: SlideElement, startingAt offset: Int = 0) {
            let input = element.runs.isEmpty ? [TextRun(element.text)] : element.runs
            guard let hit = TextRun.select(phrase, in: input, startingAt: offset) else { return nil }
            self.element = element
            segments = hit.runs
            range = hit.range
            end = hit.end
        }

        public var style: TextRun { element.textStyle(for: segments[range]) }

        public var link: String? {
            get {
                let first = segments[range.lowerBound].link
                return segments[range].allSatisfy { $0.link == first } ? first : nil
            }
            set {
                for i in range { segments[i].link = newValue }
                element.runs = segments
            }
        }

        public var excerpt: String {
            let start = segments[..<range.lowerBound].map(\.text).joined().suffix(22)
            let phrase = segments[range].map(\.text).joined()
            let end = segments[range.upperBound...].map(\.text).joined().prefix(22)
            return "\(start)[\(phrase)]\(end)"
        }

        public mutating func apply(_ change: TextChange) {
            for i in range { segments[i].style(change, inherit: false) }
            element.runs = segments
        }
    }
}

private extension TextRun {
    mutating func style(_ change: SlideElement.TextChange, inherit: Bool) {
        switch change {
        case .size(let value): size = inherit ? nil : value
        case .bold(let value): bold = inherit ? nil : value
        case .italic(let value): italic = inherit ? nil : value
        case .strike(let value): strike = inherit ? nil : value
        // A link has its own color and underline defaults.
        case .color(let value): color = inherit && link == nil ? nil : value
        case .underline(let value): underline = inherit && link == nil ? nil : value
        }
    }
}
