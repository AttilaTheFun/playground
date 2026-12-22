import SwiftUI

// Adapted from ZeroKit's Lab 10, Living Text and X-Ray, by Oskar Groth.
// https://github.com/OskarGroth/ZeroKit/tree/4966070b5ba759eb63e158c43121865d7001c4cf
// The original license follows the sample.
struct LivingTypography: View {
    @State private var document = Reflow.Document(Self.article)
    @State private var editing = false
    @State private var x: CGFloat = 0.43
    @State private var y: CGFloat = 0.42
    @GestureState private var drag: CGSize = .zero
    @State private var page = 0

    private let paper = Color(red: 0.979, green: 0.969, blue: 0.935)
    private let ink = Color(red: 0.11, green: 0.145, blue: 0.20)
    private let blue = Color(red: 0.08, green: 0.28, blue: 0.62)

    var body: some View {
        GeometryReader { proxy in
            let margin: CGFloat = proxy.size.width < 580 ? 16 : 36
            let width = max(100, min(1040, proxy.size.width - margin * 2))
            let editorHeight = min(150, proxy.size.height * 0.25)
            let height = max(80, proxy.size.height - 136 - (editing ? editorHeight + 12 : 0))
            VStack(spacing: 12) {
                HStack {
                    Text("Living Typography")
                        .font(.system(size: width < 400 ? 22 : 32, weight: .bold, design: .serif))
                    Spacer()
                    Button(editing ? "Done" : "Edit text") {
                        editing.toggle()
                        page = 0
                    }
                    .foregroundColor(blue)
                }
                .frame(height: 44)
                Rectangle().fill(ink).frame(height: 1)
                if editing {
                    TextEditor(text: Binding(
                        get: { document.text },
                        set: { document = Reflow.Document($0); page = 0 }
                    ))
                        .font(.system(size: 16))
                        .foregroundColor(ink)
                        .accessibilityLabel("Article text")
                        .frame(height: editorHeight)
                        .background(Color.white)
                }
                spread(width: width, height: height)
            }
            .frame(width: width)
            .padding(.top, 16)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
            .foregroundColor(ink)
            .background(paper)
        }
    }

    private func spread(width: CGFloat, height: CGFloat) -> some View {
        let radius = min(79, min(width, height) * 0.17)
        let dx = max(1, width - 2 * radius)
        let dy = max(1, height - 2 * radius)
        let cx = radius + bounded(x * dx + drag.width, dx)
        let cy = radius + bounded(y * dy + drag.height, dy)
        // Keep the type size stable during a drag. Smaller spreads paginate
        // rather than shrinking the article below a comfortable reading size.
        let size: CGFloat = width < 580 ? 15 : (width < 850 ? 16 : 17)
        let layout = Reflow(document: document, width: width, height: height, size: size,
                            x: cx, y: cy, radius: radius + 10, page: page)
        return VStack(spacing: 10) {
            ZStack(alignment: .topLeading) {
                ForEach(0..<layout.lines.count, id: \.self) { i in
                    let line = layout.lines[i]
                    Text(line.text)
                        .font(.system(size: size, design: .serif))
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .frame(width: line.width, height: size * 1.45, alignment: .leading)
                        .offset(x: line.x, y: line.y)
                }
                sphere(radius)
                    .gesture(DragGesture(minimumDistance: 2)
                        .updating($drag) { value, offset, _ in offset = value.translation }
                        .onEnded { value in
                            x = bounded(x * dx + value.translation.width, dx) / dx
                            y = bounded(y * dy + value.translation.height, dy) / dy
                        })
                    .accessibilityLabel("Glass orb")
                    .offset(x: cx - radius, y: cy - radius)
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .clipped()
            HStack {
                Text("Drag the glass orb").font(.caption)
                Spacer()
                if layout.page > 0 {
                    Button("Back") { page = layout.page - 1 }
                }
                Text("Page \(layout.page + 1)").font(.caption)
                if layout.more {
                    Button("Next") { page = layout.page + 1 }
                }
            }
            .foregroundColor(blue)
            .frame(height: 32)
        }
    }

    private func bounded(_ position: CGFloat, _ limit: CGFloat) -> CGFloat {
        min(limit, max(0, position))
    }

    private func sphere(_ r: CGFloat) -> some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [
                Color.white, Color(red: 0.79, green: 0.94, blue: 1),
                Color(red: 0.35, green: 0.76, blue: 0.93),
                Color(red: 0.15, green: 0.39, blue: 0.75),
                Color(red: 0.70, green: 0.91, blue: 1)
            ], center: UnitPoint(x: 0.35, y: 0.28), startRadius: 0, endRadius: r * 1.48))
            Circle().fill(Color.white.opacity(0.78))
                .frame(width: r * 0.31, height: r * 0.31)
                .offset(x: -r * 0.36, y: -r * 0.52)
            Circle().fill(Color.white.opacity(0.56))
                .frame(width: r * 0.12, height: r * 0.12)
                .offset(x: -r * 0.11, y: -r * 0.65)
        }
        .frame(width: r * 2, height: r * 2)
        .clipShape(Circle())
        .shadow(color: blue.opacity(0.24), radius: 8, x: 0, y: 5)
    }

    private static let article = """
    Typography has always lived inside rigid rectangles. From movable lead type in fifteenth-century Mainz to modern page-layout systems, words have waited in neat rectangular columns while photographs sat politely in separate boxes beside them.

    In 1957, Josef Müller-Brockmann argued that the typographic grid was not a cage, but an optical instrument for guiding the reader's eye. When proportion, negative space, and letterforms agree, a dense page suddenly feels quiet, effortless, and inevitable.

    Yet printed paper had one physical constraint that digital glass never inherited: ink dries once. On a luminous display, the measure of a line does not need to stay frozen after the press closes. A paragraph can respond to touch the same way water yields to a pebble.

    Drag this glass sphere anywhere across the spread, or choose Edit text to rewrite this essay. Watch how every serif line parts around the curved lens, keeping word rhythm intact while preserving crisp margins on both sides of the page.

    Early bookmakers in Venice — Aldus Manutius and Francesco Griffo — cut the first humanist serif types to fit into portable octavo editions that travelers could slip into a saddlebag. Clarity at small sizes depended on open counters, balanced serifs, and generous leading.

    Five centuries later, those same optical proportions govern comfortable reading on high-density displays. When letterforms align crisply to the physical pixel grid, long passages invite sustained attention without visual fatigue or shimmer.

    As the sphere glides across the central gutter, words flow smoothly around its curved silhouette with natural line breaks, as the page finds a new rhythm.

    Set the sphere down and read around it. Good craft rarely announces itself — it simply makes every interaction feel lighter, clearer, and more alive than you expected.
    """
}

// Lay out one or two columns in reading order. A row can contain two
// independent runs, one on either side of the circle.
private struct Reflow {
    struct Line {
        let text: String
        let x, y, width: CGFloat
    }

    var lines: [Line] = []
    var page = 0
    var more = false

    // Like ZeroKit, keep the words and advances between drag events. Widths
    // in ems also survive font size changes when the viewport is resized.
    struct Document {
        let text: String
        let words: [(text: String, ems: CGFloat)]

        init(_ text: String) {
            self.text = text
            var tokens: [(String, CGFloat)] = []
            for paragraph in text.split(separator: "\n", omittingEmptySubsequences: false) {
                for word in paragraph.split(whereSeparator: { $0.isWhitespace }) {
                    tokens.append((String(word), Reflow.advance(word)))
                }
                tokens.append(("", 0))
            }
            words = tokens
        }
    }

    init(document: Document, width: CGFloat, height: CGFloat, size: CGFloat,
         x: CGFloat, y: CGFloat, radius: CGFloat, page requested: Int) {
        let columns = width < 580 ? 1 : 2
        let column = columns == 1 ? width : (width - 32) / 2
        let leading = size * 1.45
        let space = size * 0.34
        let words = document.words

        // Try a height for both columns. Keep the last word fragment in
        // the cursor so that even a very long URL can cross a page boundary.
        typealias Cursor = (index: Int, remainder: String)
        func fill(from cursor: Cursor, limit: CGFloat, forceBreak: Bool = false) -> (lines: [Line], next: Cursor) {
            var (index, remainder) = cursor
            var lines: [Line] = []
            for c in 0..<columns {
                let left = CGFloat(c) * (column + 32)
                let right = left + column
                var top: CGFloat = 0
                while top + leading <= limit && index < words.count {
                    if words[index].text.isEmpty {
                        index += 1
                        top += leading * 0.57
                        continue
                    }
                    // Cut the circle at the closest edge of this line box.
                    let dy = max(0, abs(top + leading / 2 - y) - leading / 2)
                    let dx = max(0, radius * radius - dy * dy).squareRoot()
                    let spans = dx > 0 ? [(left, min(right, x - dx)), (max(left, x + dx), right)] : [(left, right)]
                    let minimumSpan = size * (forceBreak ? 1.1 : 2)
                    for (start, end) in spans where end - start >= minimumSpan {
                        var run = ""
                        var remaining = end - start
                        while index < words.count && !words[index].text.isEmpty {
                            let word = remainder.isEmpty ? words[index].text : remainder
                            let advance = remainder.isEmpty ? words[index].ems * size : Self.advance(word[...]) * size
                            if advance > remaining {
                                // Split a long URL at a grapheme boundary, never in a scalar.
                                if run.isEmpty && (advance > column || forceBreak) {
                                    var prefix = ""
                                    for letter in word {
                                        let step = Self.em(letter) * size
                                        if step > remaining { break }
                                        prefix.append(letter)
                                        remaining -= step
                                    }
                                    run = prefix
                                    remainder = String(word.dropFirst(prefix.count))
                                }
                                break
                            }
                            run += (run.isEmpty ? "" : " ") + word
                            remaining -= advance + space
                            remainder = ""
                            index += 1
                        }
                        if !run.isEmpty {
                            lines.append(Line(text: run, x: start, y: top, width: end - start))
                        }
                        if index < words.count && words[index].text.isEmpty {
                            index += 1
                            break
                        }
                    }
                    top += leading
                }
            }
            return (lines, (index, remainder))
        }

        var start: Cursor = (0, "")
        while true {
            var spread = fill(from: start, limit: height)
            // If every row is split by the orb, even an ordinary word
            // might not fit. Allow a grapheme break before giving up.
            if spread.next == start {
                spread = fill(from: start, limit: height, forceBreak: true)
            }
            more = spread.next.index < words.count
            // Very narrow windows can leave no usable span around the orb.
            if spread.next == start { more = false }
            if page < requested && more {
                start = spread.next
                page += 1
                continue
            }
            // On the final spread find the shallowest pair of columns
            // containing all the remaining words. Always keep a fitting pass.
            if columns == 2 && !more && spread.lines.count > 3 {
                var low = leading
                var high = height
                while high - low > leading / 2 {
                    let middle = (low + high) / 2
                    let trial = fill(from: start, limit: middle)
                    if trial.next.index == words.count {
                        high = middle
                        spread = trial
                    } else {
                        low = middle
                    }
                }
            }
            lines = spread.lines
            break
        }
    }

    // Approximate advances in ems keep layout entirely in the editable
    // project, without relying on platform-specific font APIs.
    private static func advance(_ word: Substring) -> CGFloat {
        word.reduce(CGFloat(0)) { $0 + em($1) }
    }

    private static func em(_ letter: Character) -> CGFloat {
        if "il.,:;!'|".contains(letter) { return 0.34 }
        if "ftj()-".contains(letter) { return 0.43 }
        if "rs".contains(letter) { return 0.52 }
        if "mwMW@".contains(letter) { return 1.03 }
        if !letter.isASCII { return 1.08 }
        return letter.isUppercase ? 0.81 : 0.63
    }
}

/*
MIT License

Copyright (c) 2026 Oskar Groth / Cindori

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/
