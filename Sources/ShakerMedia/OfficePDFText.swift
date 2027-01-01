import Foundation

/// Use exactly the same span positions, baselines and clipping as the editor.
/// Only font encoding and graphics operations are specific to PDF.
struct PDFText {
    private(set) var warnings = Set<String>()
    private(set) var commands = ""
    private(set) var fonts = Set<PDFFont>()

    init(_ box: SlideElement, page: (Double, Double), measureOnly: Bool = false) {
        let viewport = PDFViewport(box, page: page)
        let layout = OfficeTextLayout(box)
        if layout.clipped {
            warnings.insert("Text extends beyond its box and will be clipped in the PDF.")
        }
        if !measureOnly {
            commands = "q \(pdfNumber(box.textInsets.left)) \(pdfNumber(box.textInsets.top)) "
                + "\(pdfNumber(box.textWidth)) \(pdfNumber(box.textHeight)) re W n\n"
            for span in layout.spans {
                if let color = span.run.highlight {
                    commands += "\(pdfColor(color)) rg \(pdfNumber(span.x)) \(pdfNumber(span.y)) "
                    commands += "\(pdfNumber(span.width)) \(pdfNumber(span.height)) re f\n"
                }
            }
        }
        for span in layout.spans {
            let run = span.run, face = run.officeFace
            let size = run.size ?? box.fontSize
            if run.link != nil {
                warnings.insert("Links appear as text without interactive destinations in the PDF.")
            }
            if run.substitutesFont {
                warnings.insert("Some fonts use Helvetica in the PDF.")
            }
            // A PDF clipping path limits painting but not copying or extraction.
            // Skip whole glyph cells that fall outside the visible page.
            var x = span.x, start = span.x, glyphs = [PDFGlyph]()
            for scalar in run.text.unicodeScalars {
                let glyph = PDFGlyph(scalar, face: face)
                let width = Double(glyph.advance) * size / 1000
                defer { x += width }
                guard viewport.overlaps(x: x, y: span.y, width: width, height: span.height) else {
                    warnings.insert("Text outside the page is omitted from the PDF.")
                    continue
                }
                if glyphs.isEmpty { start = x }
                glyphs.append(glyph)
                if glyph.font == .extended && face != .regular {
                    warnings.insert("Greek and Cyrillic use a regular sans serif typeface in the PDF.")
                }
                guard glyph.original != nil else { continue }
                if glyph.font == face {
                    warnings.insert("Some characters appear as question marks in the PDF.")
                } else if glyph.font == face.latinFace {
                    warnings.insert("Extended Latin letters depend on the PDF reader’s font support.")
                } else if glyph.font != .symbol && glyph.font != .marks {
                    warnings.insert("Some characters depend on the PDF reader’s East Asian fonts.")
                } else if run.bold == true || run.italic == true {
                    warnings.insert("Symbols use a regular typeface in the PDF.")
                }
            }
            guard !measureOnly, !glyphs.isEmpty else { continue }
            commands += "\(pdfColor(run.color ?? box.color)) rg BT\n"
            commands += "1 0 0 -1 \(pdfNumber(start)) \(pdfNumber(span.baseline)) Tm\n"
            append(glyphs, size: size)
            commands += "ET\n"
            if run.underline == true { rule(span, size: size, offset: 0.09) }
            if run.strike == true { rule(span, size: size, offset: -0.3) }
        }
        if !measureOnly { commands += "Q\n" }
    }

    private mutating func rule(_ span: OfficeTextLayout.Span, size: Double, offset: Double) {
        let y = span.baseline + size * offset
        commands += "\(pdfNumber(span.x)) \(pdfNumber(y)) \(pdfNumber(span.width)) \(pdfNumber(size * 0.05)) re f\n"
    }

    private mutating func append(_ glyphs: [PDFGlyph], size: Double) {
        var run = glyphs[...]
        while let first = run.first {
            // PDF strings are limited to 32,767 bytes. Each Unicode scalar
            // takes up to four UTF-16 bytes plus one BOM per span. Keep
            // Symbol glyphs separate to disambiguate symbol encodings.
            let part = run.prefix(first.font == .symbol ? 1 : 8191).prefix {
                $0.font == first.font && ($0.original == nil) == (first.original == nil)
            }
            fonts.insert(first.font)
            if first.original != nil {
                var text = ""
                for glyph in part {
                    if let scalar = glyph.original { text.unicodeScalars.append(scalar) }
                }
                let hex = text.utf16.map { String(Int($0) + 65536, radix: 16).dropFirst() }.joined()
                commands += "/Span << /ActualText <feff\(hex)> >> BDC "
            }
            commands += "/\(first.font.rawValue) \(pdfNumber(size)) Tf <\(part.map(\.hex).joined())> Tj\n"
            if first.original != nil { commands += "EMC\n" }
            run = run.dropFirst(part.count)
        }
    }
}

/// Intersection of a rotated box with a page, using projections on both
/// rectangles' axes. The element transform is shared by all its glyphs.
struct PDFViewport {
    private let w: Double, h: Double, c: Double, s: Double
    private let tx: Double, ty: Double

    init(_ box: SlideElement, page: (Double, Double)) {
        w = page.0 / 2
        h = page.1 / 2
        c = cos(box.rotation * .pi / 180)
        s = sin(box.rotation * .pi / 180)
        tx = box.x + (box.width * (1 - c) + box.height * s) / 2 - w
        ty = box.y + (box.height * (1 - c) - box.width * s) / 2 - h
    }

    func overlaps(x: Double, y: Double, width: Double, height: Double) -> Bool {
        let a = width / 2, b = height / 2
        let dx = tx + c * (x + a) - s * (y + b)
        let dy = ty + s * (x + a) + c * (y + b)
        return abs(dx) < w + abs(c) * a + abs(s) * b - 0.000001 &&
               abs(dy) < h + abs(s) * a + abs(c) * b - 0.000001 &&
               abs(dx * c + dy * s) < a + abs(c) * w + abs(s) * h - 0.000001 &&
               abs(dy * c - dx * s) < b + abs(s) * w + abs(c) * h - 0.000001
    }
}
