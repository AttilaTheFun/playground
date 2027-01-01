import Foundation

/// Editable, flowing pages. All dimensions are in points.
public struct Document: Equatable, Sendable {
    public var width: Double
    public var height: Double
    public var margin: Double
    public var blocks: [Block]
    public var warnings: [String]
    public var header: String
    public var footer: String
    public var pageNumbers: Bool

    public init(width: Double = 612, height: Double = 792, margin: Double = 54,
                blocks: [Block] = [.paragraph(Paragraph(""))], warnings: [String] = [],
                header: String = "", footer: String = "", pageNumbers: Bool = false) {
        self.width = width
        self.height = height
        self.margin = margin
        self.blocks = blocks
        self.warnings = warnings
        self.header = header
        self.footer = footer
        self.pageNumbers = pageNumbers
    }

    public enum Block: Equatable, Sendable {
        case paragraph(Paragraph)
        case image(Picture)
        case table(Table)
        case pageBreak
    }

    public struct Paragraph: Equatable, Sendable {
        public enum Kind: String, CaseIterable, Sendable {
            case body, title, heading, subheading, bullet, number
        }
        public var runs: [TextRun]
        public var kind: Kind
        public var alignment: SlideElement.Alignment
        /// Named Word destination at the start of this paragraph.
        public var bookmark: String?

        public init(_ runs: [TextRun], kind: Kind = .body,
                    alignment: SlideElement.Alignment = .left, bookmark: String? = nil) {
            self.runs = runs
            self.kind = kind
            self.bookmark = bookmark
            self.alignment = alignment
        }

        public init(_ text: String, kind: Kind = .body,
                    alignment: SlideElement.Alignment = .left, bookmark: String? = nil) {
            self.init([TextRun(text)], kind: kind, alignment: alignment, bookmark: bookmark)
        }

        /// Assigning plain text replaces the paragraph's inline formatting.
        public var text: String {
            get { runs.map(\.text).joined() }
            set { runs = [TextRun(newValue)] }
        }
    }

    public struct Picture: Equatable, Sendable {
        public var data: Data
        public var width: Double
        public var height: Double
        public var alignment: SlideElement.Alignment
        public var resource: String?

        public init(_ data: Data, width: Double, height: Double,
                    alignment: SlideElement.Alignment = .center, resource: String? = nil) {
            self.data = data
            self.width = width
            self.height = height
            self.alignment = alignment
            self.resource = resource
        }
    }

    public struct Table: Equatable, Sendable {
        public var rows: [[Paragraph]]
        public var header: Bool

        public init(_ rows: [[Paragraph]], header: Bool = true) {
            self.rows = rows
            self.header = header
        }
    }

    /// One source block can produce multiple elements or continue on another page.
    public struct Page: Equatable, Sendable {
        public let slide: Slide
        /// -1 represents recurring page furniture, which is not a block.
        public let blockIndices: [Int]
    }

    public static let blockLimit = 2048
    public static let runLimit = 8192
    public static let textLimit = 512 * 1024
    public static let pictureBudget = 5 * 1024 * 1024
    public static let pageLimit = 200

    public func validate() throws {
        guard (72...1584).contains(width), (72...1584).contains(height),
              margin >= 0, min(width, height) - 2 * margin >= 36 else { throw DocumentFailure.page }
        guard (1...Self.blockLimit).contains(blocks.count), warnings.count <= 256 else {
            throw DocumentFailure.limit
        }
        guard !pageNumbers || margin >= Self.labelHeight else { throw DocumentFailure.pageNumbers }
        guard fitsLabel(header, footer: false) else { throw DocumentFailure.header }
        guard fitsLabel(footer, footer: true) else { throw DocumentFailure.footer }
        var bytes = Self.textLimit - header.utf8.count - footer.utf8.count
        var runs = Self.runLimit, cells = 2048, images = Self.pictureBudget
        for warning in warnings {
            guard warning.utf8.count <= bytes, TextRun(warning).isValid else { throw DocumentFailure.limit }
            bytes -= warning.utf8.count
        }
        var bookmarks = Set<String>(), references = Set<String>()
        func check(_ paragraph: Paragraph) throws {
            if let name = paragraph.bookmark {
                guard OfficeLink.validBookmark(name), bookmarks.insert(name).inserted else {
                    throw DocumentFailure.bookmark
                }
                bytes -= name.utf8.count
                guard bytes >= 0 else { throw DocumentFailure.limit }
            }
            guard paragraph.runs.count <= runs else { throw DocumentFailure.limit }
            runs -= paragraph.runs.count
            for run in paragraph.runs {
                guard run.isValid else { throw DocumentFailure.style }
                switch run.destination {
                case .bookmark(let name): references.insert(name)
                case .slide, .cell: throw DocumentFailure.style
                default: break
                }
                bytes -= run.text.utf8.count + (run.font?.utf8.count ?? 0) + (run.link?.utf8.count ?? 0)
                guard bytes >= 0 else { throw DocumentFailure.limit }
            }
        }
        for block in blocks {
            switch block {
            case .paragraph(let paragraph):
                try check(paragraph)
            case .pageBreak:
                break
            case .image(let picture):
                guard (0.01...65_536).contains(picture.width), (0.01...65_536).contains(picture.height),
                      picture.data.count <= images else { throw DocumentFailure.image }
                if let path = picture.resource {
                    guard path.utf8.count <= 2048,
                          let suffix = [".png", ".jpg", ".jpeg"].first(where: path.lowercased().hasSuffix)
                    else { throw DocumentFailure.image }
                    try MediaDocument.validatePath(path, suffix: suffix)
                    if picture.data.isEmpty { continue }
                }
                _ = try SlideElement.imageSize(picture.data)
                images -= picture.data.count
            case .table(let table):
                guard let columns = table.rows.first?.count, (1...16).contains(columns),
                      table.rows.count <= cells / columns else { throw DocumentFailure.table }
                cells -= table.rows.count * columns
                for row in table.rows {
                    guard row.count == columns else { throw DocumentFailure.table }
                    for paragraph in row { try check(paragraph) }
                }
            }
        }
        guard references.isSubset(of: bookmarks) else { throw DocumentFailure.missingBookmark }
    }
}

public enum DocumentFailure: LocalizedError, Equatable {
    case page, limit, style, image, table, layout, invalidWord, wordMacros, bookmark, missingBookmark
    case header, footer, pageNumbers

    public var errorDescription: String? {
        switch self {
        case .page: "Choose a page size between 1 and 22 inches with room inside the margins."
        case .header: "Keep the header on one line that fits the page. Use a margin of at least 12 pt."
        case .footer: "Keep the footer on one line with room for any page number. Use a margin of at least 12 pt."
        case .pageNumbers: "Use a margin of at least 12 pt for page numbers."
        case .limit: "Keep the document within 512 KiB of text, 2,048 blocks and 8,192 formatted runs."
        case .style: "Check the text, font, size, colors and links. Use a web link, mailto address or #bookmark:Name."
        case .bookmark: "Use a unique bookmark name up to 40 characters with letters, numbers and underscores. Start with a letter or underscore."
        case .missingBookmark: "A link points to a missing bookmark. Remove or change that link before deleting its destination."
        case .image: "Choose a PNG or JPEG up to 4 MiB. Keep all pictures within 5 MiB."
        case .table: "Use rectangular tables with 1 to 16 columns and at most 2,048 cells overall."
        case .layout: "Keep the document within 200 pages. Each text line and table row must fit on a page."
        case .invalidWord: "This file is missing a readable Word document part."
        case .wordMacros: "This Word file allows macros. Save a copy as a DOCX without macros and open the copy."
        }
    }
}
