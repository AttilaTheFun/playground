public extension Spreadsheet {
    /// Insert before a one-based coordinate. Structural edits update even
    /// absolute references. Refuse unsafe rewrites and moves off the grid.
    func insertingRow(_ row: Int, in sheet: Int) throws -> Self {
        try moving(SheetMove(row: true, at: row, deleting: false), in: sheet)
    }

    func deletingRow(_ row: Int, in sheet: Int) throws -> Self {
        try moving(SheetMove(row: true, at: row, deleting: true), in: sheet)
    }

    func insertingColumn(_ column: Int, in sheet: Int) throws -> Self {
        try moving(SheetMove(row: false, at: column, deleting: false), in: sheet)
    }

    func deletingColumn(_ column: Int, in sheet: Int) throws -> Self {
        try moving(SheetMove(row: false, at: column, deleting: true), in: sheet)
    }

    private func moving(_ move: SheetMove, in sheet: Int) throws -> Self {
        guard sheets.indices.contains(sheet) else { throw SpreadsheetFailure.selection }
        guard (1...move.limit).contains(move.at) else { throw SpreadsheetFailure.address }
        try validate()
        var result = self
        let name = sheets[sheet].name.lowercased()
        var removedLink = false
        for s in sheets.indices {
            result.sheets[s].cells = try sheets[s].cells.compactMap { cell in
                var edited = cell
                if s == sheet {
                    guard let address = SheetAddress(cell.address),
                          let next = try move.coordinate(move.index(address)) else { return nil }
                    edited = SheetCell(move.address(address, next).name, cell.content, style: cell.style, link: cell.link)
                }
                if case .cell(let location) = cell.destination {
                    let updated = try move.rewrite("=" + location, local: s == sheet, target: name)
                    if updated == "=#REF!" {
                        removedLink = true
                        edited.link = nil
                    } else { edited.link = "#cell:" + updated.dropFirst() }
                }
                if case let .formula(source, saved) = edited.content {
                    do {
                        let updated = try move.rewrite(source, local: s == sheet, target: name)
                        edited.content = .formula(updated, cached: saved)
                    } catch SpreadsheetFailure.referenceEdit {
                        throw SpreadsheetFailure.formulaEdit(sheets[s].name + "!" + cell.address)
                    }
                }
                return edited
            }
        }
        if move.row {
            result.sheets[sheet].rowHeights = try move.sizes(sheets[sheet].rowHeights)
            result.sheets[sheet].frozenRows = move.frozen(sheets[sheet].frozenRows)
        } else {
            result.sheets[sheet].columnWidths = try move.sizes(sheets[sheet].columnWidths)
            result.sheets[sheet].frozenColumns = move.frozen(sheets[sheet].frozenColumns)
        }
        result.sheets[sheet].mergedCells = try sheets[sheet].checkedMerges().compactMap { rect in
            guard let (a, b) = try move.range(rect.start, rect.end), a != b else { return nil }
            return a.name + ":" + b.name
        }
        let notice = "Links to deleted cells were removed."
        if removedLink && !result.warnings.contains(notice) { result.warnings.append(notice) }
        try result.validate()
        return result
    }
}

private struct SheetMove {
    let row: Bool
    let at: Int
    let deleting: Bool
    var limit: Int { row ? Spreadsheet.rowLimit : Spreadsheet.columnLimit }

    func index(_ point: SheetAddress) -> Int { row ? point.row : point.column }

    func address(_ point: SheetAddress, _ new: Int) -> SheetAddress {
        SheetAddress(row: row ? new : point.row, column: row ? point.column : new)
    }

    func coordinate(_ old: Int) throws -> Int? {
        if old < at { return old }
        if deleting { return old == at ? nil : old - 1 }
        guard old < limit else { throw SpreadsheetFailure.address }
        return old + 1
    }

    func frozen(_ count: Int) -> Int {
        count < at ? count : count + (deleting ? -1 : 1)
    }

    func sizes(_ old: [Int: Double]) throws -> [Int: Double] {
        var result = [Int: Double]()
        for (i, size) in old {
            if let next = try coordinate(i) { result[next] = size }
        }
        return result
    }

    // Deleting just the end of a range contracts it. A deleted single
    // reference (or an entirely removed range) becomes an explicit #REF!.
    func range(_ a: SheetAddress, _ b: SheetAddress) throws -> (SheetAddress, SheetAddress)? {
        let x = index(a), y = index(b)
        if deleting && x == at && y == at { return nil }
        let first = try coordinate(x) ?? (x > y ? x - 1 : x)
        let last = try coordinate(y) ?? (y > x ? y - 1 : y)
        return (address(a, first), address(b, last))
    }

    func rewrite(_ source: String, local: Bool, target: String) throws -> String {
        guard let parsed = try? SheetFormula(source) else { throw SpreadsheetFailure.referenceEdit }
        let bytes = Array(source.utf8)
        var output = [UInt8](), cursor = 0
        func matches(_ ref: SheetFormula.Reference) -> Bool {
            guard let name = ref.sheet else { return local }
            return name.lowercased() == target
        }
        func replace(_ span: Range<Int>, with value: String) {
            output += bytes[cursor..<span.lowerBound]
            output += value.utf8
            cursor = span.upperBound
        }
        func move(_ ref: SheetFormula.Reference, to point: SheetAddress) {
            if point != ref.address {
                if row { replace(ref.row, with: String(point.row)) }
                else { replace(ref.column, with: SheetAddress.columnName(point.column)) }
            }
        }
        // References are emitted in lexical order, never from quoted strings.
        for node in parsed.nodes {
            switch node {
            case .cell(let ref) where matches(ref):
                if let next = try coordinate(index(ref.address)) {
                    move(ref, to: address(ref.address, next))
                } else { replace(ref.full, with: "#REF!") }
            case .range(let a, let b):
                guard matches(a) == matches(b) else { throw SpreadsheetFailure.referenceEdit }
                if !matches(a) { continue }
                if let (first, last) = try range(a.address, b.address) {
                    move(a, to: first)
                    move(b, to: last)
                } else { replace(a.full.lowerBound..<b.full.upperBound, with: "#REF!") }
            default: break
            }
        }
        output += bytes[cursor...]
        return String(decoding: output, as: UTF8.self)
    }
}
