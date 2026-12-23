import SwiftUI

// Adapted from ZeroKit's Lab 10, Living Text and X-Ray, by Oskar Groth.
// https://github.com/OskarGroth/ZeroKit/tree/4966070b5ba759eb63e158c43121865d7001c4cf
// The original license follows the sample.
struct LivingTypography: View {
    @State private var document = Reflow.Document(Self.article)
    @State private var editing = false
    @State private var motion = OrbMotion()
    @State private var paused = false
    @GestureState private var drag: CGSize? = nil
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
                        motion.settle()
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
        let size: CGFloat = width < 580 ? 15 : (width < 850 ? 16 : 17)
        let leading = size * 1.45
        // Even on a three-line spread leave a full row for the reader.
        let clearance = max(0, (floor(height / leading) - 2) * leading / 2)
        let radius = min(79, min(width, height) * 0.17, max(8, clearance - 10))
        let dx = max(1, width - 2 * radius)
        let dy = max(1, height - 2 * radius)
        let area = CGSize(width: dx, height: dy)
        // Wait for a real spread before advancing the normalized position.
        let moving = width > 100 && height > 80 && !paused && !editing && drag == nil
        let cx = radius + motion.x.offset(drag?.width ?? 0, within: dx)
        let cy = radius + motion.y.offset(drag?.height ?? 0, within: dy)
        // Keep the type size stable during a drag. Smaller spreads paginate
        // rather than shrinking the article below a comfortable reading size.
        let layout = Reflow(document: document, width: width, height: height, size: size,
                            x: cx, y: cy, radius: min(clearance, radius + 10), page: page)
        return VStack(spacing: 10) {
            ZStack(alignment: .topLeading) {
                ForEach(0..<layout.lines.count, id: \.self) { i in
                    let line = layout.lines[i]
                    Text(line.text)
                        .font(.system(size: size, design: .serif))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .frame(width: line.width, height: size * 1.45, alignment: .leading)
                        .offset(x: line.x, y: line.y)
                }
                sphere(radius)
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .updating($drag) { value, offset, _ in offset = value.translation }
                        .onEnded { value in
                            var next = motion
                            next.x.release(value.translation.width, velocity: value.velocity.width, within: dx)
                            next.y.release(value.translation.height, velocity: value.velocity.height, within: dy)
                            motion = next
                        })
                    .accessibilityLabel("Glass orb")
                    .offset(x: cx - radius, y: cy - radius)
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .clipped()
            HStack {
                if !editing {
                    Button(paused ? "Resume" : "Pause") {
                        motion.settle()
                        paused.toggle()
                    }
                }
                if width >= 460 {
                    Text("Drag the glass orb").font(.caption)
                }
                Spacer()
                if layout.page > 0 {
                    Button("Back") { paused = true; page = layout.page - 1 }
                }
                Text("Page \(layout.page + 1)").font(.caption)
                if layout.more {
                    Button("Next") { paused = true; page = layout.page + 1 }
                }
            }
            .foregroundColor(blue)
            .frame(height: 32)
        }
        .task(id: moving ? area : .zero) {
            guard moving else { return }
            var previous = Date().timeIntervalSince1970
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 16_666_667) }
                catch { return }
                guard !Task.isCancelled else { return }
                let now = Date().timeIntervalSince1970
                motion.advance(seconds: now - previous, within: area)
                previous = now
            }
        }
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

    Pause the sphere and read around it. Good craft rarely announces itself — it simply makes every interaction feel lighter, clearer, and more alive than you expected.
    """
}

// Positions are fractions of the space the centre can travel. Resizing
// keeps the orb on the page. Speeds and throws are in points per second.
private struct OrbMotion {
    struct Axis {
        var position: CGFloat
        let cruise: CGFloat
        var speed: CGFloat

        init(_ position: CGFloat, cruise: CGFloat) {
            self.position = position
            self.cruise = cruise
            speed = cruise
        }

        func offset(_ distance: CGFloat, within span: CGFloat) -> CGFloat {
            min(span, max(0, position * span + distance))
        }

        mutating func release(_ distance: CGFloat, velocity: CGFloat, within span: CGFloat) {
            position = offset(distance, within: span) / span
            speed = velocity.isFinite ? max(-900, min(900, velocity)) : 0
        }

        mutating func advance(by time: CGFloat, within span: CGFloat) {
            // Integrate a throw with drag towards a gentle drift. Reflect
            // excess travel too, even across multiple edges on a tiny page.
            let target = speed < 0 ? -cruise : cruise
            let decay = exp(-3 * time)
            let travel = target * time + (speed - target) * (1 - decay) / 3
            speed = target + (speed - target) * decay
            let period = 2 * span
            var phase = (position * span + travel).truncatingRemainder(dividingBy: period)
            if phase < 0 { phase += period }
            if phase > span {
                phase = period - phase
                speed = -speed
            }
            position = phase / span
        }
    }

    var x = Axis(0.43, cruise: 32)
    var y = Axis(0.42, cruise: 21)

    // A paused drag places the sphere. Never replay a throw after reading.
    mutating func settle() {
        x.speed = 0
        y.speed = 0
    }

    mutating func advance(seconds: Double, within area: CGSize) {
        // Don't catch up on time spent in a background tab.
        let dt = CGFloat(min(0.08, max(0, seconds)))
        x.advance(by: dt, within: area.width)
        y.advance(by: dt, within: area.height)
    }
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
        let longest: CGFloat

        init(_ text: String) {
            self.text = text
            var tokens: [(String, CGFloat)] = []
            for paragraph in text.split(separator: "\n", omittingEmptySubsequences: false) {
                for word in paragraph.split(whereSeparator: { $0.isWhitespace }) {
                    tokens.append((String(word), Reflow.advance(word)))
                }
                tokens.append(("", 0))
            }
            longest = tokens.map { $0.1 }.max() ?? 0
            words = tokens
        }
    }

    init(document: Document, width: CGFloat, height: CGFloat, size: CGFloat,
         x: CGFloat, y: CGFloat, radius: CGFloat, page requested: Int) {
        let columns = width < 580 ? 1 : 2
        let column = columns == 1 ? width : (width - 32) / 2
        let leading = size * 1.45
        let space = size * 0.34
        // A sphere can touch at most this many rows, including a partial
        // row at either end. Reserve them before placing any words. Page
        // and column boundaries then depend on the document and viewport
        // alone. The spare rows let text flow down beside a moving sphere.
        let rows = Int(height / leading)
        let budget = max(1, rows - Int(ceil(2 * radius / leading)) - 1)

        // Split oversized words once, at grapheme boundaries. The same
        // units are used to plan columns and to flow around the sphere.
        var words = document.words
        if document.longest * size > column {
            words.removeAll(keepingCapacity: true)
            for word in document.words {
                if word.ems * size <= column {
                    words.append(word)
                    continue
                }
                var part = ""
                var ems: CGFloat = 0
                for letter in word.text {
                    let advance = Self.em(letter)
                    if (ems + advance) * size > column {
                        words.append((part, ems))
                        part = ""
                        ems = 0
                    }
                    part.append(letter)
                    ems += advance
                }
                words.append((part, ems))
            }
        }

        func endOfLine(_ start: Int, _ end: Int, _ span: CGFloat) -> Int {
            var index = start
            var remaining = span
            while index < end && !words[index].text.isEmpty {
                let advance = words[index].ems * size
                if advance > remaining { break }
                remaining -= advance + space
                index += 1
            }
            return index
        }

        // Plan only through the requested spread. Remember the starts
        // of full lines so the final two columns can be balanced once.
        var start = 0
        while start < words.count && words[start].text.isEmpty { start += 1 }
        while start < words.count {
            var starts = [Int]()
            var end = start
            for _ in 0..<(columns * budget) where end < words.count {
                starts.append(end)
                end = endOfLine(end, words.count, column)
                if end < words.count && words[end].text.isEmpty { end += 1 }
            }
            while end < words.count && words[end].text.isEmpty { end += 1 }
            more = end < words.count
            if page < requested && more {
                start = end
                page += 1
                continue
            }
            let split = columns == 2 ? (starts.count + 1) / 2 : starts.count
            let middle = split < starts.count ? starts[split] : end
            for c in 0..<columns {
                var index = c == 0 ? start : middle
                let stop = c == 0 ? middle : end
                let left = CGFloat(c) * (column + 32)
                let right = left + column
                for row in 0..<rows {
                    guard index < stop else { break }
                    if words[index].text.isEmpty {
                        index += 1
                        continue
                    }
                    let top = CGFloat(row) * leading
                    let dy = max(0, abs(top + leading / 2 - y) - leading / 2)
                    let dx = max(0, radius * radius - dy * dy).squareRoot()
                    let spans = dx > 0 ? [(left, min(right, x - dx)), (max(left, x + dx), right)] : [(left, right)]
                    for (a, b) in spans where b > a {
                        let next = endOfLine(index, stop, b - a)
                        guard next > index else { continue }
                        let text = words[index..<next].map(\.text).joined(separator: " ")
                        lines.append(Line(text: text, x: a, y: top, width: b - a))
                        index = next
                        if index < stop && words[index].text.isEmpty {
                            index += 1
                            break
                        }
                    }
                }
            }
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
