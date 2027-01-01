#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

#if canImport(Isomer)
import Isomer
#endif

struct SheetOrdering {
    var sort: Int?
    var descending = false
    var column: Int?
    var query = ""

    var active: Bool { sort != nil || column != nil }
    var label: String {
        var parts = [String]()
        if let sort { parts.append(SheetAddress.columnName(sort) + (descending ? " ↓" : " ↑")) }
        if let column { parts.append(SheetAddress.columnName(column) + " contains “" + query + "”") }
        return parts.joined(separator: " · ")
    }

    private static let all = Array(1...Spreadsheet.rowLimit)
    func indices(_ grid: Spreadsheet.Calculation, sheet: Int, page: Worksheet) -> [Int] {
        guard active else { return Self.all }
        return (try? ordered(grid, sheet: sheet, page: page)) ?? Self.all
    }

    func ordered(_ grid: Spreadsheet.Calculation, sheet: Int, page: Worksheet) throws -> [Int] {
        let header = max(1, page.frozenRows)
        let last = page.cells.compactMap { SheetAddress($0.address)?.row }.max() ?? 1
        guard last > header else { return Array(1...header) }
        return try Array(1...header) + grid.rowIndices(sheet: sheet, rows: (header + 1)...last,
            sortColumn: sort, descending: descending, filterColumn: column, containing: query)
    }
}

extension SpreadsheetEditor {
    struct Selection {
        let rows: [Int]
        let columns: ClosedRange<Int>
        var count: Int { rows.count * columns.count }
        var first: String { SheetAddress(row: rows.first ?? 1, column: columns.lowerBound).name }
        var last: String { SheetAddress(row: rows.last ?? 1, column: columns.upperBound).name }
    }

    func selection(_ grid: Spreadsheet.Calculation) -> Selection {
        let origin = anchor ?? point
        let columns = min(origin.column, point.column)...max(origin.column, point.column)
        let rows = ordering.indices(grid, sheet: index, page: page)
        guard let a = rows.firstIndex(of: origin.row), let b = rows.firstIndex(of: point.row) else {
            return Selection(rows: [point.row], columns: point.column...point.column)
        }
        return Selection(rows: Array(rows[min(a, b)...max(a, b)]), columns: columns)
    }

    /// Build the changed sparse cells once, preserving unselected cells and
    /// their order. Every selected style or clear operation is one undo step.
    @discardableResult
    func update(_ original: Spreadsheet, _ grid: Spreadsheet.Calculation,
                change: (inout SheetCell) -> Void) -> Bool {
        let area = selection(grid)
        let i = index
        return commit(original) { model in
            guard area.count <= Spreadsheet.cellLimit else { throw SpreadsheetFailure.cellCount }
            var cells = model.sheets[i].cells
            var positions = [String: Int]()
            for (n, cell) in cells.enumerated() { positions[cell.address] = n }
            var removed = Set<Int>()
            for row in area.rows {
                for column in area.columns {
                    let name = SheetAddress(row: row, column: column).name
                    if let n = positions[name] {
                        change(&cells[n])
                        if cells[n].content == .blank && cells[n].style == SheetStyle() && cells[n].link == nil { removed.insert(n) }
                    } else {
                        var cell = SheetCell(name, .blank)
                        change(&cell)
                        if cell.content != .blank || cell.style != SheetStyle() || cell.link != nil { cells.append(cell) }
                    }
                }
            }
            var changed = model
            changed.sheets[i].cells = cells.enumerated().compactMap { removed.contains($0.offset) ? nil : $0.element }
            return changed
        }
    }

    private func convert(_ original: Spreadsheet, _ grid: Spreadsheet.Calculation) {
        var count = 0
        let applied = update(original, grid) { cell in
            guard let number = cell.content.convertibleNumber else { return }
            cell.content = .number(number)
            count += 1
        }
        converted = applied ? count : nil
    }

    func copySelection(_ grid: Spreadsheet.Calculation) {
        let area = selection(grid)
        do {
            let values = try grid.copied(sheet: index, rows: area.rows, columns: area.columns)
            copied = values
            #if canImport(Isomer)
            Clipboard.string = values.text
            #endif
            issue = nil
            copyText = values.text
            panel = .range
        } catch { issue = error.localizedDescription }
    }

    func openPaste() {
        guard !ordering.active else {
            issue = "Reset the view before pasting so that adjacent rows stay together."
            return
        }
        issue = nil
        copyText = nil
        pasteTarget = book
        // A browser cannot read the system clipboard synchronously. Offer
        // the last local copy explicitly and let the user paste over it.
        #if canImport(Isomer) && !os(WASI)
        pasteText = Clipboard.string ?? ""
        #else
        pasteText = copied?.text ?? ""
        #endif
        panel = .range
    }

    func rangeControls(_ grid: Spreadsheet.Calculation) -> some View {
        let area = selection(grid)
        let model = book
        let i = index
        let address = current
        return VStack(alignment: .leading, spacing: 12) {
            if let original = pasteTarget {
                Text("Paste at \(current)").font(.headline)
                Text(copied?.matches(pasteText) == true
                    ? "Last copied cells. Values keep their types. Paste new text below to replace this selection."
                    : "Tabs separate columns. Formulas and numbers stay literal. Use Convert to Numbers after pasting.")
                    .font(.caption).foregroundColor(.secondary)
                Text("Pasting replaces existing values in the destination.").font(.caption)
                TextEditor(text: $pasteText)
                    .frame(height: 96)
                    .overlay {
                        Rectangle().stroke(Color.secondary.opacity(0.4))
                            .allowsHitTesting(false)
                    }
                    .accessibilityLabel("Paste tab-separated text")
                    .accessibilityIdentifier("spreadsheet-paste-text")
                HStack {
                    Button("Apply Paste") {
                        if commit(original, { try $0.pasting(pasteText, at: address, in: i, matching: copied) }) { finishPaste() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(pasteText.isEmpty)
                    .accessibilityIdentifier("spreadsheet-apply-paste")
                    Button("Cancel") { finishPaste() }
                        .accessibilityIdentifier("spreadsheet-paste-cancel")
                }
            } else {
                Text(area.count == 1 ? "1 cell" : "\(area.count) cells").font(.headline)
                Text(anchor == nil ? "Choose Range to include more cells." : "Select the other corner in the grid. Choose End to finish selecting.")
                    .font(.caption).foregroundColor(.secondary)
                HStack {
                    Button("Copy") { copySelection(grid) }.accessibilityIdentifier("spreadsheet-copy-range")
                    Button("Paste…") { openPaste() }.accessibilityIdentifier("spreadsheet-paste-range")
                }
                if let copyText {
                    Text("Values for copying. An apostrophe protects text that could run as a formula.")
                        .font(.caption).foregroundColor(.secondary)
                    TextEditor(text: .constant(copyText))
                        .frame(height: 68)
                        .accessibilityLabel("Tab-separated values to copy")
                        .accessibilityIdentifier("spreadsheet-copy-text")
                }
                Divider()
                Button("Convert to Numbers") { convert(model, grid) }
                    .accessibilityIdentifier("spreadsheet-convert")
                if let converted {
                    Text(converted == 1 ? "Converted 1 cell." : "Converted \(converted) cells.")
                        .font(.callout).accessibilityIdentifier("spreadsheet-converted")
                }
                Text("Only decimal text changes. Leading zeros, formulas and more than 15 digits stay as written.")
                    .font(.caption).foregroundColor(.secondary)
                Divider()
                if page.mergedRange(at: address) != nil {
                    Button("Unmerge") { commit(model) { try $0.unmerging(address, in: i) } }
                        .accessibilityIdentifier("spreadsheet-unmerge")
                } else {
                    Button("Merge Cells") {
                        if commit(model, { try $0.merging(area.first + ":" + area.last, in: i) }) {
                            anchor = nil
                            if let start = SheetAddress(area.first) { viewport = start }
                        }
                    }
                    .disabled(area.count < 2 || ordering.active)
                    .accessibilityIdentifier("spreadsheet-merge")
                }
                Button("Clear Values") { update(model, grid) { $0.content = .blank } }
                    .accessibilityIdentifier("spreadsheet-clear")
            }
        }
    }

    func finishPaste() {
        pasteTarget = nil
        pasteText = ""
        anchor = nil
        panel = nil
        issue = nil
    }
}
#endif
