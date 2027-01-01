import Foundation

public extension Document {
    func swiftSource() throws -> String {
        try validate()
        var source = """
        import ShakerEditor
        import ShakerMedia

        #Editor("Document") {
            Document(width: \(literal(width)), height: \(literal(height)), margin: \(literal(margin)), blocks: [

        """
        for block in blocks {
            let expression: String
            switch block {
            case .pageBreak: expression = ".pageBreak"
            case .paragraph(let p): expression = ".paragraph(\(p.swiftExpression))"
            case .table(let table):
                let rows = table.rows.map { row in
                    "            [" + row.map(\.swiftExpression).joined(separator: ", ") + "],\n"
                }.joined()
                expression = ".table(.init([\n" + rows + "        ], header: \(table.header)))"
            case .image(let picture):
                let data = picture.resource.map { "resource: " + quoted($0) }
                    ?? "encoded: " + quoted(picture.data.base64EncodedString())
                let size = "width: \(literal(picture.width)), height: \(literal(picture.height))"
                expression = ".image(.init(\(data), \(size), alignment: .\(picture.alignment.rawValue)))"
            }
            source += "        \(expression),\n"
            guard source.utf8.count <= 8_388_608 else { throw MediaFailure.limit }
        }
        source += "    ]" + swiftWarnings(warnings)
        if !header.isEmpty { source += ", header: \(quoted(header))" }
        if !footer.isEmpty { source += ", footer: \(quoted(footer))" }
        if pageNumbers { source += ", pageNumbers: true" }
        source += ")\n}\n"
        guard source.utf8.count <= 8_388_608 else { throw MediaFailure.limit }
        return source
    }

    init(swiftSource: String) throws {
        self = try RecipeReader.officeSource(swiftSource, editor: "Document") { try $0.document() }
    }

    var resourcePaths: [String] {
        var unique = Set<String>()
        return blocks.compactMap {
            guard case .image(let picture) = $0, let path = picture.resource, unique.insert(path).inserted else { return nil }
            return path
        }
    }

    var hasNewPictures: Bool {
        blocks.contains {
            guard case .image(let picture) = $0 else { return false }
            return picture.resource == nil
        }
    }

    func resolving(_ read: (String) throws -> Data) throws -> Self {
        try validate()
        var result = self
        var pictures = OfficePictures(limit: Self.pictureBudget)
        for (index, block) in blocks.enumerated() {
            guard case .image(var picture) = block, let path = picture.resource else { continue }
            picture.data = try pictures.load(path, from: read)
            result.blocks[index] = .image(picture)
        }
        try result.validate()
        return result
    }

    func storingPictures(in folder: String) throws -> (document: Document, files: [MediaResource]) {
        try validate()
        var result = self
        var pictures = OfficePictures(limit: Self.pictureBudget)
        for (index, block) in blocks.enumerated() {
            guard case .image(var picture) = block, picture.resource == nil else { continue }
            picture.resource = try pictures.store(picture.data, in: folder)
            result.blocks[index] = .image(picture)
        }
        return (result, pictures.files)
    }
}

public extension Document.Picture {
    init(resource: String, width: Double, height: Double, alignment: SlideElement.Alignment = .center) {
        self.init(Data(), width: width, height: height, alignment: alignment, resource: resource)
    }

    init(encoded: String, width: Double, height: Double, alignment: SlideElement.Alignment = .center) {
        self.init(SlideElement.picture(encoded) ?? Data(), width: width, height: height, alignment: alignment)
    }
}

private extension Document.Paragraph {
    var swiftExpression: String {
        var input: String
        if runs.count == 1, let run = runs.first, run == TextRun(run.text) {
            input = quoted(run.text)
        } else {
            input = "[" + runs.map(\.swiftExpression).joined(separator: ", ") + "]"
        }
        if kind != .body { input += ", kind: .\(kind.rawValue)" }
        if alignment != .left { input += ", alignment: .\(alignment.rawValue)" }
        if let bookmark { input += ", bookmark: \(quoted(bookmark))" }
        return ".init(" + input + ")"
    }
}

extension RecipeReader {
    mutating func document() throws -> Document {
        try expect("{")
        try expect("Document(")
        var document = Document()
        if take("width:") { document.width = try number(); try expect(",") }
        if take("height:") { document.height = try number(); try expect(",") }
        if take("margin:") { document.margin = try number(); try expect(",") }
        try expect("blocks:")
        var runs = Document.runLimit, cells = 2_048
        document.blocks = try officeArray(limit: Document.blockLimit) { r in
            if r.take(".pageBreak") { return .pageBreak }
            if r.take(".paragraph(") {
                let paragraph = try r.paragraph(budget: &runs)
                try r.expect(")")
                return .paragraph(paragraph)
            }
            if r.take(".table(") {
                try r.expect(".init(")
                let rows: [[Document.Paragraph]] = try r.officeArray(limit: cells) { row in
                    let fields = try row.officeArray(limit: min(16, cells)) { try $0.paragraph(budget: &runs) }
                    guard !fields.isEmpty else { throw DocumentFailure.table }
                    cells -= fields.count
                    return fields
                }
                var header = true
                if r.take(",") { try r.expect("header:"); header = try r.officeBool() }
                try r.expect(")")
                try r.expect(")")
                return .table(.init(rows, header: header))
            }
            try r.expect(".image(")
            try r.expect(".init(")
            let data: Data
            var path: String?
            if r.take("resource:") {
                path = try r.officeString(limit: 2048)
                data = Data()
            } else {
                try r.expect("encoded:")
                let raw = try r.blob(limit: ((Deck.pictureLimit + 2) / 3) * 4)
                guard let bytes = SlideElement.picture(raw) else { throw DocumentFailure.image }
                data = bytes
            }
            try r.expect(",")
            try r.expect("width:")
            let width: Double = try r.number()
            try r.expect(",")
            try r.expect("height:")
            var picture = Document.Picture(data, width: width, height: try r.number(), resource: path)
            if r.take(",") { try r.expect("alignment:"); picture.alignment = try r.officeEnum() }
            try r.expect(")")
            try r.expect(")")
            return .image(picture)
        }
        try officeFields(["warnings:", "header:", "footer:", "pageNumbers:"]) { label, r in
            switch label {
            case "warnings:": document.warnings = try r.officeWarnings()
            case "header:": document.header = try r.officeString()
            case "footer:": document.footer = try r.officeString()
            case "pageNumbers:": document.pageNumbers = try r.officeBool()
            default: throw MediaFailure.invalidSource
            }
        }
        try expect("}")
        try document.validate()
        return document
    }

    private mutating func paragraph(budget: inout Int) throws -> Document.Paragraph {
        try expect(".init(")
        skip()
        let runs: [TextRun]
        if bytes.first == 34 { runs = [TextRun(try officeString())] }
        else { runs = try officeArray(limit: budget) { try $0.officeRun() } }
        budget -= runs.count
        guard budget >= 0 else { throw DocumentFailure.limit }
        var paragraph = Document.Paragraph(runs)
        try officeFields(["kind:", "alignment:", "bookmark:"]) { field, r in
            if field == "kind:" { paragraph.kind = try r.officeEnum() }
            else if field == "alignment:" { paragraph.alignment = try r.officeEnum() }
            else { paragraph.bookmark = try r.officeString(limit: 160) }
        }
        return paragraph
    }
}
