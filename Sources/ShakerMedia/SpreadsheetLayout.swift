struct SheetRectangle {
    let start: SheetAddress
    let end: SheetAddress

    init(_ range: String) throws {
        let parts = range.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let first = SheetAddress(String(parts[0])),
              let last = SheetAddress(String(parts[1])), first != last,
              first.row <= last.row, first.column <= last.column else { throw SpreadsheetFailure.merge }
        start = first
        end = last
    }

    var name: String { start.name + ":" + end.name }

    func contains(_ position: SheetAddress) -> Bool {
        (start.row...end.row).contains(position.row) && (start.column...end.column).contains(position.column)
    }

    func overlaps(_ other: Self) -> Bool {
        start.row <= other.end.row && other.start.row <= end.row &&
        start.column <= other.end.column && other.start.column <= end.column
    }
}

extension Worksheet {
    func checkedMerges() throws -> [SheetRectangle] {
        guard mergedCells.count <= 256 else { throw SpreadsheetFailure.merge }
        var rectangles = [SheetRectangle]()
        for name in mergedCells {
            guard name.utf8.count <= 17 else { throw SpreadsheetFailure.merge }
            let next = try SheetRectangle(name)
            guard !rectangles.contains(where: next.overlaps) else { throw SpreadsheetFailure.merge }
            rectangles.append(next)
        }
        return rectangles
    }

    /// The canonical range containing this cell, or nil for an unmerged cell.
    public func mergedRange(at address: String) -> String? {
        guard let position = SheetAddress(address) else { return nil }
        return merge(containing: position)?.name
    }

    /// The address that owns the value and style, even if only the far edge
    /// of a merged cell is visible on the current page.
    public func contentAddress(at position: SheetAddress) -> SheetAddress {
        merge(containing: position)?.start ?? position
    }

    private func merge(containing position: SheetAddress) -> SheetRectangle? {
        for range in mergedCells {
            if let rectangle = try? SheetRectangle(range), rectangle.contains(position) { return rectangle }
        }
        return nil
    }
}

public extension Spreadsheet {
    /// A merge refuses to hide non-empty values. Styled blanks remain intact.
    func merging(_ range: String, in sheet: Int) throws -> Self {
        guard sheets.indices.contains(sheet) else { throw SpreadsheetFailure.selection }
        guard range.utf8.count <= 17 else { throw SpreadsheetFailure.merge }
        var result = self
        result.sheets[sheet].mergedCells.append(try SheetRectangle(range).name)
        try result.validate()
        return result
    }

    /// Unmerge by any cell within the rectangle.
    func unmerging(_ address: String, in sheet: Int) throws -> Self {
        guard sheets.indices.contains(sheet) else { throw SpreadsheetFailure.selection }
        guard let point = SheetAddress(address) else { throw SpreadsheetFailure.address }
        var result = self
        result.sheets[sheet].mergedCells = try sheets[sheet].mergedCells.filter {
            try !SheetRectangle($0).contains(point)
        }
        try result.validate()
        return result
    }
}
