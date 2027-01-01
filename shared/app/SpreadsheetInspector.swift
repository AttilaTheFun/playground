#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

extension SpreadsheetEditor {
    func inspector(_ section: Panel, _ grid: Spreadsheet.Calculation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if pasteTarget == nil && review == nil {
                HStack {
                    Text(verbatim: section.rawValue.capitalized + " · " + title)
                        .font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Button("Close") { panel = nil; issue = nil }
                        .accessibilityIdentifier("spreadsheet-close")
                }
                .frame(minHeight: 38)
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    switch section {
                    case .range: rangeControls(grid)
                    case .format: formatControls(grid)
                    case .tools: tools(grid)
                    case .files: fileControls(grid)
                    }
                }
                .padding(.vertical, 5)
                .padding(.trailing, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(section.rawValue + (pasteTarget != nil ? "-paste" : review != nil ? "-review" : ""))
            .accessibilityIdentifier("spreadsheet-inspector-scroll")
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 4)
    }

    private func formatControls(_ grid: Spreadsheet.Calculation) -> some View {
        let original = book
        let sheet = index
        let address = current
        let cell = grid.cell(sheet: sheet, address: address) ?? SheetCell(address, .blank)
        let style = cell.style
        func apply(_ change: (inout SheetStyle) -> Void) {
            update(original, grid) { change(&$0.style) }
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                option("Bold", "bold", style.bold) { apply { $0.bold = !style.bold } }
                option("Italic", "italic", style.italic) { apply { $0.italic = !style.italic } }
                Button("Reset") { apply { $0 = SheetStyle() } }
                    .accessibilityIdentifier("spreadsheet-reset-style")
            }
            step("Type size", value: style.fontSize, amount: 1, range: 1...409) { n in apply { $0.fontSize = n } }
            HStack(spacing: 5) {
                ForEach(SheetStyle.Alignment.allCases, id: \.rawValue) { alignment in
                    let name = alignment == .automatic ? "Auto" : alignment.rawValue.capitalized
                    option(name, "align-" + alignment.rawValue, style.alignment == alignment) {
                        apply { $0.alignment = alignment }
                    }
                }
            }
            palette("Text", value: style.color) { color in apply { $0.color = color ?? 0 } }
            palette("Fill", value: style.fill) { color in apply { $0.fill = color } }
            Divider()
            if anchor == nil {
                CellLinkField(address: address, value: cell.link ?? "") { link in
                    var change = cell
                    change.link = link.isEmpty ? nil : link
                    return commit(original) { try $0.setting(change, in: sheet) }
                }
                .id("\(sheet):\(address):\(cell.link ?? "")")
                .disabled(draft != nil)
            } else {
                Text("Choose one cell to edit its link.").font(.caption)
            }
            Divider()
            Text("Number format").font(.headline)
            ForEach(SheetStyle.Format.allCases, id: \.rawValue) { format in
                let name = format == .dateTime ? "Date & Time" : format.rawValue.capitalized
                let example = SheetStyle(format: format).formatted(.number(0.5), date1904: original.date1904)
                HStack {
                    option(name, "number-" + format.rawValue, format == style.format) { apply { $0.format = format } }
                    Spacer(minLength: 0)
                    Text(verbatim: example).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
            }
            Text("Dates use the \(original.date1904 ? "1904" : "1900") system. Times use fractions of a day. Percent multiplies by 100. Currency uses USD.")
                .font(.caption).foregroundColor(.secondary)
        }
    }

    private func option(_ title: String, _ id: String, _ selected: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).font(.caption.bold())
                .foregroundColor(selected ? Color.white : Color.primary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 6).frame(minHeight: 38)
                .background(selected ? Color.accentColor : Color.secondary.opacity(0.1))
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(selected ? "Selected" : ""))
        .accessibilityIdentifier("spreadsheet-" + id)
    }

    private func palette(_ label: String, value: UInt32?, set: @escaping (UInt32?) -> Void) -> some View {
        let names = ["Black", "White", "Ocean", "Forest", "Rose", "Mint", "Gold"]
        let colors: [UInt32] = [0x000000, 0xffffff, 0x27509d, 0x184a48, 0xb5314b, 0xc7f3e4, 0xffdfac]
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(verbatim: label).font(.subheadline.bold())
                Spacer()
                Button("Reset") { set(nil) }.font(.caption)
            }
            HStack(spacing: 5) {
                ForEach(colors.indices, id: \.self) { i in
                    Button { set(colors[i]) } label: {
                        Circle().fill(Color.slide(colors[i]))
                            .frame(width: 24, height: 24)
                            .overlay { Circle().stroke(value == colors[i] ? Color.accentColor : Color.secondary,
                                                       lineWidth: value == colors[i] ? 3 : 0.5) }
                            .frame(width: 27, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(Text(verbatim: label + " " + names[i]))
                    .accessibilityIdentifier("spreadsheet-" + label.lowercased() + "-" + names[i].lowercased())
                }
            }
        }
    }

    private func step(_ name: String, value: Double, amount: Double, range: ClosedRange<Double>,
                      apply: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: name).font(.caption.bold())
            Spacer(minLength: 0)
            Button("−") { apply(max(range.lowerBound, value - amount)) }
                .accessibilityLabel("Decrease \(name)").disabled(value <= range.lowerBound)
            Text(verbatim: SheetValue.number(value.rounded()).display).monospacedDigit().font(.caption)
            Button("+") { apply(min(range.upperBound, value + amount)) }
                .accessibilityLabel("Increase \(name)").disabled(value >= range.upperBound)
        }
    }

    private func tools(_ grid: Spreadsheet.Calculation) -> some View {
        let model = book
        let i = index
        let sheet = page
        let r = point.row, c = point.column
        let col = SheetAddress.columnName(c)
        func modify(_ change: (inout Worksheet) -> Void) {
            commit(model) { original in
                var result = original
                change(&result.sheets[i])
                return result
            }
        }
        return VStack(alignment: .leading, spacing: 12) {
            TextField("Sheet name", text: $rename)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("spreadsheet-name")
            Button("Rename Sheet") { commit(model) { try $0.renaming(sheet: i, to: rename) } }
                .disabled(rename == sheet.name)
                .accessibilityIdentifier("spreadsheet-rename")
            Divider()
            orderControls(grid, column: c)
            Divider()
            dimensionCommands(model, row: true, label: "Row \(r)")
            step("Row \(r) height", value: sheet.rowHeights[r] ?? 31, amount: 6, range: 25...409) { height in
                modify { $0.rowHeights[r] = height }
            }
            Divider()
            dimensionCommands(model, row: false, label: "Column \(col)")
            step("Width of \(col)", value: sheet.columnWidths[c] ?? 104, amount: 12, range: 48...1024) { width in
                modify { $0.columnWidths[c] = width }
            }
            Divider()
            Button(sheet.frozenRows == 0 ? "Freeze Through Row \(r)" : "Unfreeze Rows") {
                modify { $0.frozenRows = sheet.frozenRows == 0 ? r : 0 }
            }
            .accessibilityIdentifier("spreadsheet-freeze-rows")
            Button(sheet.frozenColumns == 0 ? "Freeze Through \(col)" : "Unfreeze Columns") {
                modify { $0.frozenColumns = sheet.frozenColumns == 0 ? c : 0 }
            }
            .accessibilityIdentifier("spreadsheet-freeze-columns")
            Text("Only frozen headers that fit stay in view.").font(.caption).foregroundColor(.secondary)
        }
    }

    private func dimensionCommands(_ original: Spreadsheet, row: Bool, label: String) -> some View {
        let axis = row ? "row" : "column"
        return VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: label).font(.subheadline.bold())
            HStack {
                Button(row ? "Insert Above" : "Insert Left") { insert(original, row: row) }
                    .accessibilityIdentifier("spreadsheet-add-" + axis)
                Button("Delete") { remove(original, row: row) }
                    .accessibilityLabel("Delete entire \(axis)")
                    .accessibilityIdentifier("spreadsheet-delete-" + axis)
            }
            .disabled(ordering.active)
        }
    }

    private func insert(_ original: Spreadsheet, row: Bool) {
        let i = index, target = point
        if commit(original, { model in
            if row { return try model.insertingRow(target.row, in: i) }
            return try model.insertingColumn(target.column, in: i)
        }) { anchor = nil }
    }

    private func remove(_ original: Spreadsheet, row: Bool) {
        let i = index, target = point
        if commit(original, { model in
            if row { return try model.deletingRow(target.row, in: i) }
            return try model.deletingColumn(target.column, in: i)
        }) { anchor = nil }
    }

    private func orderControls(_ grid: Spreadsheet.Calculation, column: Int) -> some View {
        let col = SheetAddress.columnName(column)
        func apply(_ update: (inout SheetOrdering) -> Void) {
            var next = ordering
            update(&next)
            do {
                let rows = try next.ordered(grid, sheet: index, page: page)
                if !rows.contains(point.row) { viewport = SheetAddress(row: rows.last ?? 1, column: column) }
                anchor = nil
                issue = nil
                ordering = next
            } catch { issue = error.localizedDescription }
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text("View by column \(col)").font(.subheadline.bold())
            HStack {
                option("Ascending", "sort-up", ordering.sort == column && !ordering.descending) {
                    apply { $0.sort = column; $0.descending = false }
                }
                option("Descending", "sort-down", ordering.sort == column && ordering.descending) {
                    apply { $0.sort = column; $0.descending = true }
                }
            }
            HStack {
                TextField("Contains…", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("spreadsheet-filter")
                Button("Filter") { apply { $0.column = filter.isEmpty ? nil : column; $0.query = filter } }
                    .accessibilityIdentifier("spreadsheet-set-filter")
            }
            Text("Keeps the header and frozen rows first. Only the view changes.")
                .font(.caption).foregroundColor(.secondary)
        }
        .disabled(!page.mergedCells.isEmpty)
    }
}

/// The draft is local to one selected cell. Inspecting a link never opens it.
private struct CellLinkField: View {
    let address: String
    let value: String
    let apply: (String) -> Bool
    @State private var draft: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Link for \(address)").font(.headline)
            TextField("https://, mailto: or #cell:Sheet1!A1", text: Binding(
                get: { draft ?? value }, set: { draft = $0 }))
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("spreadsheet-link")
            HStack {
                Button("Set Link") {
                    if apply(draft ?? value) { draft = nil }
                }
                .disabled((draft ?? value) == value)
                .accessibilityIdentifier("spreadsheet-link-save")
                Button("Remove Link") { if apply("") { draft = nil } }
                    .disabled(value.isEmpty)
                    .accessibilityIdentifier("spreadsheet-link-remove")
            }
        }
    }
}
#endif
