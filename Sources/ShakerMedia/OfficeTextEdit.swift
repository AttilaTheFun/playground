import Foundation

public extension TextRun {
    /// Reconcile an edit from a plain text field. The changed stretch takes
    /// the style of the first replaced character. At a run boundary, new
    /// text follows the preceding span. Unchanged sides keep their styling.
    static func replacing(_ input: [TextRun], with value: String) -> [TextRun] {
        if input.isEmpty { return [TextRun(value)] }
        var runs = input
        if runs.count == 1 { runs[0].text = value; return runs }
        if runs.allSatisfy({ $0.text.isEmpty }) { runs[0].text = value; return [runs[0]] }
        let old = runs.map(\.text).joined().unicodeScalars, new = value.unicodeScalars
        let prefix = zip(old, new).prefix { $0 == $1 }.count
        let tail = zip(old.dropFirst(prefix).reversed(), new.dropFirst(prefix).reversed())
            .prefix { $0 == $1 }.count
        let end = old.count - tail
        let insertion = String(new.dropFirst(prefix).dropLast(tail))
        var offset = 0, replaced = false
        var result = [TextRun]()
        for var span in runs {
            let units = span.text.unicodeScalars
            let next = offset + units.count
            var replacement = String(units.prefix(max(0, prefix - offset)))
            if !replaced && (prefix < next || (prefix == end && prefix == next)) {
                replacement += insertion
                replaced = true
            }
            replacement += String(units.dropFirst(max(0, end - offset)))
            if !replacement.isEmpty {
                span.text = replacement
                result.append(span)
            }
            offset = next
        }
        if result.isEmpty { runs[0].text = value; runs = [runs[0]] }
        else { runs = result }
        return runs
    }

    /// Select the next occurrence, wrapping once. Offsets count Unicode
    /// scalars. The selection may span several styles. Its first and last
    /// run are split at the match boundaries to allow a local style change.
    static func select(_ query: String, in runs: [TextRun], startingAt start: Int = 0)
        -> (runs: [TextRun], range: Range<Int>, end: Int)? {
        guard start >= 0, !query.isEmpty else { return nil }
        let text = runs.map(\.text).joined()
        let cursor = text.unicodeScalars.index(text.startIndex, offsetBy: min(start, text.unicodeScalars.count))
        guard let match = text.range(of: query, range: cursor..<text.endIndex) ?? text.range(of: query) else { return nil }
        let first = text[..<match.lowerBound].unicodeScalars.count
        let last = text[..<match.upperBound].unicodeScalars.count
        var result = [TextRun]()
        var offset = 0, lower: Int?, upper = 0
        for run in runs {
            let units = run.text.unicodeScalars
            let next = offset + units.count
            defer { offset = next }
            guard !units.isEmpty, next > first, offset < last else { result.append(run); continue }
            var section = run
            if offset < first {
                section.text = String(units.prefix(first - offset))
                result.append(section)
            }
            if lower == nil { lower = result.count }
            section.text = String(units.dropFirst(max(0, first - offset)).dropLast(max(0, next - last)))
            result.append(section)
            upper = result.count
            if next > last {
                section.text = String(units.suffix(next - last))
                result.append(section)
            }
        }
        guard let lower else { return nil }
        return (result, lower..<upper, last)
    }
}

public extension SlideElement {
    /// Keep the surrounding styles and links intact when typing in a text
    /// box. Assigning to text directly is still available for plain text.
    mutating func replaceText(_ value: String) {
        if runs.isEmpty { text = value }
        else { runs = TextRun.replacing(runs, with: value) }
    }
}
