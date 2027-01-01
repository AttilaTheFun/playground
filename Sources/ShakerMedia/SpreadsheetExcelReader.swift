import Foundation

public extension Spreadsheet {
    /// Load worksheet data from an OOXML package without opening links,
    /// running macros, or using an installed spreadsheet application.
    /// The workbook can contain 20,000 cell records across all sheets,
    /// including styled blanks. Each worksheet can use up to 8 MiB of XML
    /// and 300,000 elements and attributes combined.
    /// Defined names are omitted. Formulas that use them retain their source
    /// and any saved result. Check `warnings` for import losses and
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
    var styles = [SheetStyle()]
    var shared = [String]()
    var remainingCells = Spreadsheet.cellLimit
    var remainingText = Spreadsheet.textLimit
    var remainingSizes = Spreadsheet.cellLimit
    private var warnings = [String]()

    init(parts: [String: Data]) { self.parts = parts }

    func warn(_ message: String) {
        if !warnings.contains(message) { warnings.append(message) }
    }

    func consume(_ text: String, limit: Int = 32_767) throws {
        guard text.utf8.count <= min(remainingText, limit) else { throw SpreadsheetFailure.text }
        remainingText -= text.utf8.count
    }

    private func xml(_ part: String, _ name: String) throws -> OfficeXML {
        guard let bytes = parts[part] else { throw SpreadsheetFileFailure.workbook }
        let node = try OfficeXML.parse(bytes, worksheet: name == "worksheet")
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
            let relevant = ["worksheet", "styles", "sharedStrings", "officeDocument", "custom-properties"]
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
                }
            }
        }
        if workbook.sheetChild("definedNames") != nil { warn("Named ranges and print settings are omitted.") }
        if workbook.sheetChild("externalReferences") != nil { warn("External links were not loaded.") }
        let links = try links(for: path)
        if let stylePath = try only("styles", in: links) {
            styles = try ExcelStyles.read(xml(stylePath, "styleSheet"), warn: warn)
        }
        if let strings = try only("sharedStrings", in: links) {
            for item in try xml(strings, "sst").children where item.name == "si" {
                guard shared.count < Spreadsheet.cellLimit else { throw SpreadsheetFailure.cellCount }
                shared.append(try richText(item))
            }
        }
        let date1904 = workbook.sheetChild("workbookPr")?.sheetFlag("date1904") == true
        var sheets = [Worksheet]()
        var seen = Set<String>()
        let entries = workbook.sheetChild("sheets")?.children.filter { $0.name == "sheet" } ?? []
        guard entries.count <= Spreadsheet.sheetLimit else { throw SpreadsheetFailure.sheetCount }
        let names = Set(try entries.compactMap { try $0.attributes["name"].map(ExcelText.decode)?.lowercased() })
        for item in entries {
            guard sheets.count < Spreadsheet.sheetLimit else { throw SpreadsheetFailure.sheetCount }
            guard let name = item.attributes["name"], let id = item.attributes["r:id"],
                  let link = links[id], link.type == "worksheet", seen.insert(link.path).inserted
            else { throw SpreadsheetFileFailure.workbook }
            if let state = item.attributes["state"], state != "visible" { warn("Hidden sheets are visible.") }
            let page = try xml(link.path, "worksheet")
            var sheet = try worksheet(page, name: ExcelText.decode(name), date1904: date1904)
            if let hyperlinks = page.sheetChild("hyperlinks") {
                try cellLinks(hyperlinks, path: link.path, names: names, sheet: &sheet)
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
                            warn("Some saved formula results differed from the recalculated values.")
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

    func richText(_ node: OfficeXML) throws -> String {
        var encodedBudget = 7 * 32_767
        var text = ""
        func collect(_ container: OfficeXML) throws {
            for child in container.children {
                switch child.name {
                case "t":
                    // Each XML string escapes its own text. Joining first could
                    // turn a literal split across runs ("_x00" + "41_") into A.
                    guard child.text.utf8.count <= encodedBudget else { throw SpreadsheetFailure.text }
                    encodedBudget -= child.text.utf8.count
                    text += try ExcelText.decode(child.text)
                    if !child.children.isEmpty { warn("Unsupported cell text markup was omitted.") }
                case "r":
                    warn("Rich text is kept as plain text.")
                    try collect(child)
                case "rPr": continue
                case "rPh", "phoneticPr":
                    warn("Cell phonetic annotations were omitted.")
                case "AlternateContent":
                    // Never concatenate a producer's extension with its fallback.
                    if let fallback = child.sheetChild("Fallback") {
                        warn("Some cell text uses the file’s fallback content.")
                        try collect(fallback)
                    } else { warn("Unsupported cell text markup was omitted.") }
                default: warn("Unsupported cell text markup was omitted.")
                }
            }
        }
        try collect(node)
        return text
    }
}

private extension ExcelReader {
    func cellLinks(_ links: OfficeXML, path: String, names: Set<String>, sheet: inout Worksheet) throws {
        let targets = try self.links(for: path, worksheet: true)
        var positions = [String: Int]()
        for (i, cell) in sheet.cells.enumerated() { positions[cell.address] = i }
        var seen = Set<String>()
        let merges = try sheet.checkedMerges()
        for node in links.children where node.name == "hyperlink" {
            guard let ref = node.attributes["ref"], let point = SheetAddress(ref),
                  !merges.contains(where: { $0.start != point && $0.contains(point) }) else {
                warn("Links on ranges, hidden merged cells and cells outside the grid were omitted.")
                continue
            }
            let address = point.name
            guard seen.insert(address).inserted else {
                if let i = positions[address] { sheet.cells[i].link = nil }
                warn("Cells with conflicting links were left unlinked.")
                continue
            }
            let link: String
            if let id = node.attributes["r:id"] {
                guard let relation = targets[id] else {
                    warn("Missing or unsupported cell link destinations were omitted.")
                    continue
                }
                if let fragment = node.attributes["location"] {
                    // Excel writers can split a web URL at '#'. A location
                    // alongside an external target is never a sheet jump.
                    guard OfficeLink(relation.path) == .web, !relation.path.contains("#"),
                          let decoded = try? ExcelText.decode(fragment),
                          OfficeLink(relation.path + "#" + decoded) == .web else {
                        warn("Ambiguous cell links with both an external target and a location were omitted.")
                        continue
                    }
                    link = relation.path + "#" + decoded
                } else { link = relation.path }
            } else {
                guard let target = node.attributes["location"], let location = try? ExcelText.decode(target),
                      let ref = SheetFormula.linkTarget(location),
                      ref.sheet.map({ names.contains($0.lowercased()) }) ?? true,
                      OfficeLink("#cell:" + location) != nil else {
                    warn("Internal links to names, ranges or missing sheet locations were omitted.")
                    continue
                }
                link = "#cell:" + location
            }
            if node.attributes["tooltip"] != nil { warn("Cell link tooltips were omitted.") }
            try consume(link, limit: 2048)
            if let i = positions[address] {
                sheet.cells[i].link = link
            } else {
                guard remainingCells > 0 else { throw SpreadsheetFailure.cellCount }
                remainingCells -= 1
                positions[address] = sheet.cells.count
                var content = SheetCell.Content.blank
                if let display = node.attributes["display"] {
                    let text = try ExcelText.decode(display)
                    try consume(text)
                    content = .text(text)
                }
                sheet.cells.append(SheetCell(address, content, link: link))
            }
        }
    }
}
