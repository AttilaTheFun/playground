import Foundation

public extension Deck {
    /// One page per slide, in points. Speaker notes stay in the editable deck.
    func pdf() throws -> Data {
        try validate()
        return try OfficePDF(width: width, height: height, slides: slides).data()
    }

    /// Rendering trade-offs callers can present before generating a PDF.
    var pdfWarnings: [String] {
        guard (try? validate()) != nil else { return [] }
        return OfficePDF(width: width, height: height, slides: slides).warnings
    }
}

/// Deck and Document validate their own content and page budgets first.
struct OfficePDF {
    let width: Double
    let height: Double
    let slides: [Slide]

    func data() throws -> Data {
        var writer = PDFWriter()
        var fontIDs = [PDFFont: Int]()
        var pages = [Int]()
        var images = [Data: Int]()
        var pngBudget = 128 * 1024 * 1024
        for (page, slide) in slides.enumerated() {
            var content = "1 0 0 -1 0 \(pdfNumber(height)) cm\n"
            content += "\(pdfColor(slide.background)) rg 0 0 \(pdfNumber(width)) \(pdfNumber(height)) re f\n"
            var pageFonts = Set<PDFFont>()
            var pageImages = Set<Int>()
            var fillAlphas = Set<Int>()
            for (index, element) in slide.elements.enumerated() {
                content += "q \(element.pdfTransform) cm\n"
                if element.kind == .image {
                    let view = PDFViewport(element, page: (width, height))
                    guard view.overlaps(x: 0, y: 0, width: element.width, height: element.height) else {
                        content += "Q\n"
                        continue
                    }
                    guard let data = element.image else { throw PDFError.invalidImage }
                    let id: Int
                    if let existing = images[data] {
                        id = existing
                    } else {
                        let name = "object \(index + 1) on page \(page + 1)"
                        do {
                            id = try writer.image(data, name: name, remainingBytes: &pngBudget)
                        } catch PDFError.invalidImage {
                            throw OfficePicture.Invalid(name: name)
                        }
                        images[data] = id
                    }
                    pageImages.insert(id)
                    let h = pdfNumber(element.height)
                    content += "q \(pdfNumber(element.width)) 0 0 -\(h) 0 \(h) cm /Im\(id) Do Q\n"
                }
                if element.fill != nil, element.fillOpacity < 1, element.kind != .line, element.kind != .image {
                    // Only the non-stroking paint is translucent. Restore the
                    // graphics state before drawing the label or highlight.
                    let alpha = Int((element.fillOpacity * 100_000).rounded())
                    fillAlphas.insert(alpha)
                    content += "q /A\(alpha) gs \(element.pdfPath)Q\n"
                } else {
                    content += element.pdfPath
                }
                if element.hasPDFText {
                    let text = PDFText(element, page: (width, height))
                    pageFonts.formUnion(text.fonts)
                    content += text.commands
                }
                content += "Q\n"
            }
            let fonts = try PDFFont.allCases.filter(pageFonts.contains).map { font in
                let id = try fontIDs[font] ?? font.embed(in: &writer)
                fontIDs[font] = id
                return "/\(font.rawValue) \(id) 0 R"
            }.joined(separator: " ")
            let objects = pageImages.sorted().map { "/Im\($0) \($0) 0 R" }.joined(separator: " ")
            let states = fillAlphas.sorted().map {
                "/A\($0) << /Type /ExtGState /ca \(pdfNumber(Double($0) / 100_000)) >>"
            }.joined(separator: " ")
            let transparency = states.isEmpty ? "" : " /ExtGState << \(states) >>"
            let stream = try writer.stream("", Data(content.utf8))
            pages.append(writer.object("""
                << /Type /Page /Parent 2 0 R /Contents \(stream) 0 R
                /Resources << /Font << \(fonts) >> /XObject << \(objects) >>\(transparency) >> >>
                """))
        }
        return writer.finish(pages: pages, width: width, height: height)
    }

    var warnings: [String] {
        var warnings = Set<String>()
        for slide in slides {
            for element in slide.elements where element.hasPDFText {
                warnings.formUnion(PDFText(element, page: (width, height), measureOnly: true).warnings)
            }
        }
        return warnings.sorted()
    }
}

private extension SlideElement {
    var hasPDFText: Bool { !text.isEmpty && width > 0 && height > 0 }

    var pdfTransform: String {
        // The page already has the slide's downward Y axis. Rotate around
        // the local rectangle's centre, then place that centre on the slide.
        let angle = rotation * .pi / 180
        let c = cos(angle), s = sin(angle)
        let tx = x + (width * (1 - c) + height * s) / 2
        let ty = y + (height * (1 - c) - width * s) / 2
        return [c, s, -s, c, tx, ty].map(pdfNumber).joined(separator: " ")
    }

    var pdfPath: String {
        guard kind != .image else { return "" }
        let outline = kind == .line ? (stroke ?? color) : stroke
        let interior = kind == .line ? nil : fill
        var command = ""
        if let interior { command += "\(pdfColor(interior)) rg " }
        if let outline, strokeWidth > 0 {
            command += "\(pdfColor(outline)) RG \(pdfNumber(strokeWidth)) w "
        }
        guard !command.isEmpty else { return "" }
        switch kind {
        case .line:
            command += "0 0 m \(pdfNumber(width)) \(pdfNumber(height)) l "
        case .ellipse:
            let a = width / 2, b = height / 2, k = 0.5522847498307936
            let corners = [
                [a * (1 + k), 0, width, b * (1 - k), width, b],
                [width, b * (1 + k), a * (1 + k), height, a, height],
                [a * (1 - k), height, 0, b * (1 + k), 0, b],
                [0, b * (1 - k), a * (1 - k), 0, a, 0],
            ]
            command += "\(pdfNumber(a)) 0 m "
            for corner in corners {
                command += corner.map(pdfNumber).joined(separator: " ") + " c "
            }
            command += "h "
        default:
            command += "0 0 \(pdfNumber(width)) \(pdfNumber(height)) re "
        }
        if interior == nil { return command + "S\n" }
        return command + (outline != nil && strokeWidth > 0 ? "B\n" : "f\n")
    }
}

enum PDFError: LocalizedError {
    case invalidImage, unsupportedPNG, unsupportedJPEG, typeface, limit

    var errorDescription: String? {
        switch self {
        case .typeface: "The Greek and Cyrillic font is unavailable."
        case .invalidImage: "PDF export found unreadable image data. Replace the affected image."
        case .unsupportedPNG: "For PDF export, use a non-interlaced 8-bit PNG or an RGB JPEG."
        case .unsupportedJPEG: "For PDF export, use an 8-bit grayscale or RGB JPEG."
        case .limit: "This PDF is too large. Reduce the resolution of the images and try again."
        }
    }
}

/// PDF real tokens cannot contain exponents or locale-specific separators.
func pdfNumber(_ value: Double) -> String {
    let rounded = Int64((abs(value) * 100_000).rounded())
    var result = (value < 0 && rounded != 0 ? "-" : "") + String(rounded / 100_000)
    if rounded % 100_000 != 0 {
        var digits = String((rounded % 100_000) + 100_000).dropFirst()
        while digits.last == "0" { digits.removeLast() }
        result += "." + digits
    }
    return result
}

func pdfColor(_ rgb: UInt32) -> String {
    [16, 8, 0].map { pdfNumber(Double((rgb >> $0) & 255) / 255) }.joined(separator: " ")
}

/// Classic xref table. Reserve objects 1 and 2 for the catalog and page tree.
/// All lengths and positions count bytes, including for binary image streams.
struct PDFWriter {
    private var output = Data("%PDF-1.7\n%âãÏÓ\n".utf8)
    private var offsets = [0, 0, 0]

    private mutating func write(_ text: String) {
        output.append(contentsOf: text.utf8)
    }

    mutating func object(_ body: String) -> Int {
        let id = offsets.count
        offsets.append(output.count)
        write("\(id) 0 obj\n\(body)\nendobj\n")
        return id
    }

    mutating func stream(_ entries: String, _ data: Data) throws -> Int {
        guard output.count + data.count <= 64 * 1024 * 1024 else { throw PDFError.limit }
        let id = offsets.count
        offsets.append(output.count)
        write("\(id) 0 obj\n<< \(entries) /Length \(data.count) >>\nstream\n")
        output.append(data)
        write("\nendstream\nendobj\n")
        return id
    }

    mutating func finish(pages: [Int], width: Double, height: Double) -> Data {
        let children = pages.map { "\($0) 0 R" }.joined(separator: " ")
        offsets[1] = output.count
        write("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
        offsets[2] = output.count
        write("2 0 obj\n<< /Type /Pages /Count \(pages.count) /Kids [\(children)]\n")
        write("/MediaBox [0 0 \(pdfNumber(width)) \(pdfNumber(height))] >>\nendobj\n")
        let xref = output.count
        write("xref\n0 \(offsets.count)\n0000000000 65535 f \n")
        for offset in offsets.dropFirst() {
            let digits = String(offset)
            write(String(repeating: "0", count: 10 - digits.count) + digits + " 00000 n \n")
        }
        write("trailer\n<< /Size \(offsets.count) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n")
        return output
    }
}
