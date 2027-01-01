import Foundation

public extension Spreadsheet {
    /// Load worksheet data from an OOXML package without opening links,
    /// running macros, or using an installed spreadsheet application.
    /// The workbook can contain 20,000 cell records across all sheets,
    /// including styled blanks. Each worksheet can use up to 8 MiB of XML
    /// and 300,000 elements and attributes combined.
    /// Chart sheets and defined names are omitted. Arrays, data tables,
    /// oversized formulas and shared formulas that cannot be expanded use
    /// saved results when available. Check `warnings` for import losses and
    /// `Calculation.warning(sheet:address:)` before using a historical value.
    static func importingExcel(_ data: Data) throws -> Self {
        try ExcelReader(parts: OfficeArchive.read(data)).read()
    }
}

private struct ExcelLink {
    let type: String
    let path: String
}

final class ExcelReader {
    private let parts: [String: Data]
    var styles = [ExcelStyles.Entry()]
    var shared = [Label]()
    var remainingCells = Spreadsheet.cellLimit
    private var remainingText = Spreadsheet.textLimit
    var remainingSizes = Spreadsheet.cellLimit
    private var warnings = [String]()
    private var locations = [String: Int]()

    init(parts: [String: Data]) { self.parts = parts }

    func warn(_ message: String) {
        guard warnings.count < 128, !warnings.contains(message) else { return }
        warnings.append(message)
        remainingText -= message.utf8.count
    }

    // Keep repeated losses readable even when a style or shared formula covers
    // thousands of cells. The workbook permits 128 notices of 1 KiB each.
    func report(_ issue: String, at location: String) {
        if let i = locations[issue] {
            guard !warnings[i].hasSuffix("…") else { return }
            let more = warnings[i].utf8.count + location.utf8.count < 512 ? ", " + location : ", …"
            warnings[i] += more
            remainingText -= more.utf8.count
        } else if warnings.count < 127 {
            locations[issue] = warnings.count
            let message = issue + " " + location
            warnings.append(message)
            remainingText -= message.utf8.count
        } else {
            warn("Additional import notices were omitted.")
        }
    }

    func consume(_ text: String, at location: String, limit: Int = 32_767) throws {
        guard text.utf8.count <= limit else {
            throw SpreadsheetFileFailure.unsupported("\(location) exceeds the \(officeCount(limit))-byte text limit.")
        }
        guard text.utf8.count <= remainingText else {
            throw SpreadsheetFileFailure.unsupported("Workbook text exceeds 2 MiB at \(location).")
        }
        remainingText -= text.utf8.count
    }

    private func xml(_ part: String, _ name: String, worksheet: String? = nil) throws -> OfficeXML {
        guard let bytes = parts[part] else { throw SpreadsheetFileFailure.workbook }
        let node: OfficeXML
        do {
            node = try OfficeXML.parse(bytes, worksheet: name == "worksheet")
        } catch {
            guard let worksheet else { throw error }
            throw SpreadsheetFileFailure.unsupported("Could not open worksheet \(worksheet). \(error.localizedDescription)")
        }
        guard node.name == name else { throw SpreadsheetFileFailure.workbook }
        return node
    }

    private func links(for part: String, worksheet: Bool = false) throws -> [String: ExcelLink] {
        let components = part.split(separator: "/")
        let path = (components.dropLast().map(String.init) + ["_rels", String(components.last ?? "") + ".rels"]).joined(separator: "/")
        if worksheet && parts[path] == nil { return [:] }
        let root = try xml(path, "Relationships")
        var seen = Set<String>()
        var links = [String: ExcelLink]()
        for node in root.children where node.name == "Relationship" {
            guard let id = node.attributes["Id"], let url = node.attributes["Type"],
                  let target = node.attributes["Target"], let kind = url.split(separator: "/").last,
                  !id.isEmpty, seen.insert(id).inserted else { throw SpreadsheetFileFailure.workbook }
            if worksheet {
                if OfficeLink.relationship(url, is: "hyperlink"), node.attributes["TargetMode"] == "External",
                   OfficeLink(target)?.isExternal == true {
                    links[id] = ExcelLink(type: "hyperlink", path: target)
                } else if kind == "hyperlink" {
                    warn("Unsupported worksheet link targets were omitted. Only web links and single mailto addresses with an optional subject are supported externally.")
                }
                continue
            }
            if node.attributes["TargetMode"] == "External" {
                warn("External links were not loaded.")
                continue
            }
            let relevant = ["worksheet", "chartsheet", "styles", "sharedStrings", "officeDocument", "custom-properties"]
            if relevant.contains(String(kind)) {
                let target = try OfficeArchive.resolve(target, relativeTo: part)
                links[id] = ExcelLink(type: String(kind), path: target)
            } else if ["externalLink", "vbaProject", "connections", "pivotCacheDefinition"].contains(String(kind)) {
                warn("Macros, external connections and pivot tables are not imported.")
            }
        }
        return links
    }

    private func only(_ kind: String, in links: [String: ExcelLink]) throws -> String? {
        let matches = links.values.filter { $0.type == kind }
        guard matches.count <= 1 else { throw SpreadsheetFileFailure.workbook }
        return matches.first?.path
    }

    func read() throws -> Spreadsheet {
        let root = try links(for: "")
        guard let path = try only("officeDocument", in: root) else { throw SpreadsheetFileFailure.workbook }
        let workbook = try xml(path, "workbook")
        if let properties = try only("custom-properties", in: root) {
            for node in try xml(properties, "Properties").children
            where node.attributes["name"]?.hasPrefix("Shaker.Spreadsheet.Warning.") == true {
                if let message = node.sheetChild("lpwstr")?.text {
                    guard warnings.count < 128, message.utf8.count <= 1024 else { throw SpreadsheetFailure.text }
                    warnings.append(message)
                    remainingText -= message.utf8.count
                }
            }
        }
        if workbook.sheetChild("definedNames") != nil { warn("Named ranges and print settings are omitted.") }
        if workbook.sheetChild("externalReferences") != nil { warn("External links were not loaded.") }
        let links = try links(for: path)
        if let stylePath = try only("styles", in: links) {
            styles = try ExcelStyles.read(xml(stylePath, "styleSheet"))
        }
        if let strings = try only("sharedStrings", in: links) {
            for item in try xml(strings, "sst").children where item.name == "si" {
                guard shared.count < Spreadsheet.cellLimit else { throw SpreadsheetFailure.cellCount }
                shared.append(try richText(item, at: "shared string \(shared.count)"))
            }
        }
        let date1904 = workbook.sheetChild("workbookPr")?.sheetFlag("date1904") == true
        var sheets = [Worksheet]()
        var seen = Set<String>()
        var entries = [(name: String, path: String)]()
        for item in workbook.sheetChild("sheets")?.children ?? [] where item.name == "sheet" {
            guard let raw = item.attributes["name"], let id = item.attributes["r:id"],
                  let link = links[id], seen.insert(link.path).inserted
            else { throw SpreadsheetFileFailure.workbook }
            let name = try ExcelText.decode(raw)
            guard name.utf16.count <= 31, !name.unicodeScalars.contains(where: { $0.value < 32 })
            else { throw SpreadsheetFailure.sheetName }
            if link.type == "chartsheet" {
                report("Chart sheet omitted.", at: name)
                continue
            }
            guard link.type == "worksheet" else { throw SpreadsheetFileFailure.workbook }
            guard entries.count < Spreadsheet.sheetLimit else {
                throw SpreadsheetFileFailure.unsupported("Worksheet \(name) exceeds the limit of 16 worksheets.")
            }
            if let state = item.attributes["state"], state != "visible" { report("Hidden sheet is visible.", at: name) }
            entries.append((name, link.path))
        }
        guard !entries.isEmpty else { throw SpreadsheetFileFailure.unsupported("This workbook has no worksheets to open.") }
        let names = Set(entries.map { $0.name.lowercased() })
        for (name, path) in entries {
            try consume(name, at: name)
            let page = try xml(path, "worksheet", worksheet: name)
            var sheet = try worksheet(page, name: name, date1904: date1904)
            if let hyperlinks = page.sheetChild("hyperlinks") {
                try cellLinks(hyperlinks, path: path, names: names, sheet: &sheet)
            }
            if let merges = page.sheetChild("mergeCells") {
                applyMerges(merges, to: &sheet)
            }
            sheets.append(sheet)
        }
        var result = Spreadsheet(sheets: sheets, warnings: warnings, date1904: date1904)
        try result.validate()
        // A cache is only necessary when the expression cannot be evaluated.
        // Discard matching computed results, preserving every unknown result.
        do {
            let snapshot = try result.calculated()
            for s in sheets.indices {
                for (index, cell) in sheets[s].cells.enumerated() {
                    if case let .formula(source, cache?) = cell.content,
                       snapshot.warning(sheet: s, address: cell.address) == nil {
                        if snapshot.value(sheet: s, address: cell.address) != cache {
                            report("Some saved formula results differed from the recalculated values.", at: sheets[s].name + "!" + cell.address)
                        }
                        result.sheets[s].cells[index].content = .formula(source)
                    }
                }
            }
        } catch SpreadsheetFailure.calculationLimit {
            warn("Some formulas exceeded the calculation limit. Their saved results are kept.")
        }
        result.warnings = warnings
        try result.validate()
        return result
    }

    // Clean shared strings just once, but report omissions at the cells using
    // them. Excel may encode XML-forbidden controls in otherwise valid text.
    struct Label {
        let text: String
        var omissions: [String]

        init(_ raw: String, omissions: [String] = []) {
            func supported(_ scalar: Unicode.Scalar) -> Bool {
                switch scalar.value {
                case 0...8, 11, 12, 14...31, 0xfffe, 0xffff: false
                default: true
                }
            }
            self.omissions = omissions
            if raw.unicodeScalars.allSatisfy(supported) {
                text = raw
            } else {
                text = String(raw.unicodeScalars.filter(supported))
                self.omissions.append("Unsupported control characters were removed.")
            }
        }
    }

    func richText(_ node: OfficeXML, at location: String) throws -> Label {
        var encodedBudget = 7 * 32_767
        var text = ""
        var omissions = [String]()
        func omit(_ issue: String) {
            if !omissions.contains(issue) { omissions.append(issue) }
        }
        func collect(_ container: OfficeXML) throws {
            for child in container.children {
                switch child.name {
                case "t":
                    // Each XML string escapes its own text. Joining first could
                    // turn a literal split across runs ("_x00" + "41_") into A.
                    guard child.text.utf8.count <= encodedBudget else {
                        throw SpreadsheetFileFailure.unsupported("\(location) exceeds the 32,767-byte text limit.")
                    }
                    encodedBudget -= child.text.utf8.count
                    text += try ExcelText.decode(child.text)
                    if !child.children.isEmpty { omit("Unsupported cell text markup was omitted.") }
                case "r":
                    omit("Rich text is kept as plain text.")
                    try collect(child)
                case "rPr":
                    for issue in ExcelStyles.fontOmissions(child) { omit(issue) }
                case "rPh", "phoneticPr":
                    omit("Cell phonetic annotations were omitted.")
                case "AlternateContent":
                    // Never concatenate a producer's extension with its fallback.
                    if let fallback = child.sheetChild("Fallback") {
                        omit("Some cell text uses the file’s fallback content.")
                        try collect(fallback)
                    } else { omit("Unsupported cell text markup was omitted.") }
                default: omit("Unsupported cell text markup was omitted.")
                }
            }
        }
        try collect(node)
        return Label(text, omissions: omissions)
    }
}

private extension ExcelReader {
    func cellLinks(_ links: OfficeXML, path: String, names: Set<String>, sheet: inout Worksheet) throws {
        let targets = try self.links(for: path, worksheet: true)
        var positions = [String: Int]()
        for (i, cell) in sheet.cells.enumerated() { positions[cell.address] = i }
        var seen = Set<String>()
        for node in links.children where node.name == "hyperlink" {
            guard let ref = node.attributes["ref"], let point = SheetAddress(ref) else {
                report("Links on ranges and cells outside the grid were omitted.", at: sheet.name)
                continue
            }
            let address = point.name
            let location = sheet.name + "!" + address
            guard seen.insert(address).inserted else {
                if let i = positions[address] { sheet.cells[i].link = nil }
                report("Cells with conflicting links were left unlinked.", at: location)
                continue
            }
            let link: String
            if let id = node.attributes["r:id"] {
                guard let relation = targets[id] else {
                    report("Missing or unsupported cell link destinations were omitted.", at: location)
                    continue
                }
                if let fragment = node.attributes["location"] {
                    // Excel writers can split a web URL at '#'. A location
                    // alongside an external target is never a sheet jump.
                    guard OfficeLink(relation.path) == .web, !relation.path.contains("#"),
                          let decoded = try? ExcelText.decode(fragment),
                          OfficeLink(relation.path + "#" + decoded) == .web else {
                        report("Ambiguous cell links with both an external target and a location were omitted.", at: location)
                        continue
                    }
                    link = relation.path + "#" + decoded
                } else { link = relation.path }
            } else {
                guard let target = node.attributes["location"], let location = try? ExcelText.decode(target),
                      let ref = SheetFormula.linkTarget(location),
                      ref.sheet.map({ names.contains($0.lowercased()) }) ?? true,
                      OfficeLink("#cell:" + location) != nil else {
                    report("Internal links to names, ranges or missing sheet locations were omitted.", at: location)
                    continue
                }
                link = "#cell:" + location
            }
            if node.attributes["tooltip"] != nil { report("Cell link tooltips were omitted.", at: location) }
            try consume(link, at: location, limit: 2048)
            if let i = positions[address] {
                sheet.cells[i].link = link
            } else {
                guard remainingCells > 0 else {
                    throw SpreadsheetFileFailure.unsupported("The link at \(location) exceeds the limit of 20,000 cells.")
                }
                remainingCells -= 1
                positions[address] = sheet.cells.count
                var content = SheetCell.Content.blank
                if let display = node.attributes["display"] {
                    let label = try Label(ExcelText.decode(display))
                    for issue in label.omissions { report(issue, at: location) }
                    try consume(label.text, at: location)
                    content = .text(label.text)
                }
                sheet.cells.append(SheetCell(address, content, link: link))
            }
        }
    }
}
