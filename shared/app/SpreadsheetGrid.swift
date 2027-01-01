#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

/// Only instantiate the cells that fit. Page boundaries follow the actual
/// row heights and column widths. Frozen labels leave room for a moving cell.
private struct SheetBand {
    struct Item: Identifiable {
        let id: Int
        let offset: CGFloat
        let size: CGFloat
        let fixed: Bool
        var center: CGFloat { offset + size / 2 }
    }

    var items = [Item]()
    var previous: Int?
    var next: Int?

    init(_ ids: [Int], active: Int, frozen: Int, sizes: [Int: Double], extent: CGFloat,
         header: CGFloat, minimum: CGFloat, standard: CGFloat, limit: Int) {
        func size(_ id: Int) -> CGFloat { max(minimum, CGFloat(sizes[id] ?? Double(standard))) }
        let available = max(1, extent - header)
        var offset = header
        var i = 0
        while i < ids.count, i < limit - 1, ids[i] <= frozen {
            let length = size(ids[i])
            if offset + length + minimum > extent || offset + length > header + available * 0.55 { break }
            items.append(Item(id: ids[i], offset: offset, size: length, fixed: true))
            offset += length
            i += 1
        }
        let fixed = items.count
        let start = offset
        let selection = ids.firstIndex(of: active) ?? 0
        while i < ids.count {
            let length = min(size(ids[i]), extent - start)
            if items.count > fixed && (offset + length > extent || items.count >= limit) {
                if i > selection {
                    next = ids[i]
                    break
                }
                previous = ids[i - 1]
                items.removeLast(items.count - fixed)
                offset = start
            }
            guard length > 0 else { break }
            items.append(Item(id: ids[i], offset: offset, size: length, fixed: false))
            offset += length
            i += 1
        }
    }
}

private struct SheetTile: Identifiable {
    let address: SheetAddress
    let visible: SheetAddress
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat
    let selected: Bool
    var id: String { address.name }
}

@MainActor struct SpreadsheetGrid: View {
    let page: Worksheet
    let sheet: Int
    let grid: Spreadsheet.Calculation
    let date1904: Bool
    let rows: [Int]
    let viewport: SheetAddress
    let point: SheetAddress
    let anchor: SheetAddress?
    let compact: Bool
    let select: (SheetAddress) -> Void

    private var gutter: CGFloat { compact ? 34 : 46 }
    private let heading: CGFloat = 30
    private let pager: CGFloat = 36
    private let ink = Color(red: 0.06, green: 0.12, blue: 0.23)
    private let tint = Color(red: 0.88, green: 0.94, blue: 0.99)
    private let line = Color(red: 0.80, green: 0.83, blue: 0.87)

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = max(0, proxy.size.height - pager)
            let x = SheetBand(Array(1...Spreadsheet.columnLimit), active: viewport.column, frozen: page.frozenColumns,
                              sizes: page.columnWidths, extent: w, header: gutter, minimum: 48,
                              standard: compact ? 82 : 104, limit: 16)
            let y = SheetBand(rows, active: viewport.row, frozen: page.frozenRows, sizes: page.rowHeights,
                              extent: h, header: heading, minimum: compact ? 38 : 25,
                              standard: compact ? 40 : 31, limit: 35)
            let cells = tiles(x, y)
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Color.white
                    header("", gutter, heading, active: false)
                        .position(x: gutter / 2, y: heading / 2)
                    ForEach(x.items) { item in
                        header(SheetAddress.columnName(item.id), item.size, heading, active: item.id == viewport.column)
                            .position(x: item.center, y: heading / 2)
                    }
                    ForEach(y.items) { item in
                        header(String(item.id), gutter, item.size, active: item.id == viewport.row)
                            .position(x: gutter / 2, y: item.center)
                    }
                    ForEach(cells) { tile in cell(tile) }
                    // A merged heading can straddle a frozen pane. Mark the
                    // visible cell edges without drawing through its text.
                    if let fixed = x.items.last(where: { $0.fixed }) {
                        let edge = fixed.offset + fixed.size
                        divider(2, heading, edge, heading / 2)
                        ForEach(cells.filter { abs($0.x + $0.width - edge) < 0.5 }) { tile in
                            divider(2, tile.height, edge, tile.y + tile.height / 2)
                        }
                    }
                    if let fixed = y.items.last(where: { $0.fixed }) {
                        let edge = fixed.offset + fixed.size
                        divider(gutter, 2, gutter / 2, edge)
                        ForEach(cells.filter { abs($0.y + $0.height - edge) < 0.5 }) { tile in
                            divider(tile.width, 2, tile.x + tile.width / 2, edge)
                        }
                    }
                }
                .frame(width: w, height: h, alignment: .topLeading)
                .clipped()
                .simultaneousGesture(DragGesture(minimumDistance: 36).onEnded { gesture in
                    let t = gesture.translation
                    if abs(t.width) > abs(t.height) { turn(t.width < 0 ? x.next : x.previous, horizontal: true) }
                    else { turn(t.height < 0 ? y.next : y.previous, horizontal: false) }
                })
                navigation(x, y)
            }
        }
    }

    private func divider(_ width: CGFloat, _ height: CGFloat, _ x: CGFloat, _ y: CGFloat) -> some View {
        Rectangle().fill(Color.secondary.opacity(0.65)).frame(width: width, height: height)
            .position(x: x, y: y).allowsHitTesting(false)
    }

    private func tiles(_ x: SheetBand, _ y: SheetBand) -> [SheetTile] {
        var merged = [SheetAddress: SheetAddress]()
        var bounds = [SheetAddress: (CGFloat, CGFloat, SheetAddress)]()
        for range in page.mergedCells {
            let pair = range.split(separator: ":")
            guard pair.count == 2, let a = SheetAddress(String(pair[0])), let b = SheetAddress(String(pair[1])) else { continue }
            let columns = x.items.filter { (a.column...b.column).contains($0.id) }
            let rows = y.items.filter { (a.row...b.row).contains($0.id) }
            guard let first = columns.first, let top = rows.first else { continue }
            let id = SheetAddress(row: top.id, column: first.id)
            for row in rows {
                for col in columns { merged[SheetAddress(row: row.id, column: col.id)] = id }
            }
            bounds[id] = (columns.reduce(0) { $0 + $1.size }, rows.reduce(0) { $0 + $1.size }, a)
        }
        let origin = anchor ?? point
        let a = rows.firstIndex(of: origin.row) ?? 0
        let b = rows.firstIndex(of: point.row) ?? 0
        let columns = min(point.column, origin.column)...max(point.column, origin.column)
        var result = [SheetTile]()
        for row in y.items {
            let selected = (min(a, b)...max(a, b)).contains(rows.firstIndex(of: row.id) ?? -1)
            for col in x.items {
                let address = SheetAddress(row: row.id, column: col.id)
                if let first = merged[address], first != address { continue }
                let (width, height, owner) = bounds[address] ?? (col.size, row.size, address)
                result.append(SheetTile(address: owner, visible: address, x: col.offset, y: row.offset,
                                        width: width, height: height,
                                        selected: owner == point || (selected && columns.contains(col.id))))
            }
        }
        return result
    }

    private func cell(_ tile: SheetTile) -> some View {
        let address = tile.id
        let item = grid.cell(sheet: sheet, address: address)
        let style = item?.style ?? SheetStyle()
        let linked = item?.link != nil
        let raw = grid.value(sheet: sheet, address: address)
        let label = style.formatted(raw, date1904: date1904)
        let warning = grid.warning(sheet: sheet, address: address)
        let active = point == tile.address
        return Button { select(tile.visible) } label: {
            Text(verbatim: label)
                .underline(linked)
                .font(.system(size: min(36, max(10, CGFloat(style.fontSize) * 1.18)), weight: style.bold ? .bold : .regular))
                .italic(style.italic).monospacedDigit().lineLimit(1)
                .foregroundColor(warning == nil ? Color.slide(linked && style.color == 0 ? 0x135BA9 : style.color) : Color.red)
                .padding(.horizontal, 6)
                .frame(width: tile.width, height: tile.height, alignment: alignment(style, raw))
                .background(style.fill.map(Color.slide) ?? Color.white)
                .overlay {
                    Rectangle().fill(Color.accentColor.opacity(tile.selected ? 0.12 : 0))
                        .overlay {
                            Rectangle().strokeBorder(tile.selected ? Color.accentColor : line, lineWidth: active ? 2 : 0.5)
                        }
                }
                .clipped().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Cell \(address)"))
        .accessibilityValue(Text(verbatim: label + (linked ? ". Linked cell" : "") + (warning.map { ". " + $0 } ?? "") + (active ? ". Selected" : "")))
        .accessibilityIdentifier("spreadsheet-cell-\(address)")
        .position(x: tile.x + tile.width / 2, y: tile.y + tile.height / 2)
    }

    private func alignment(_ style: SheetStyle, _ value: SheetValue) -> Alignment {
        switch style.alignment {
        case .center: return .center
        case .left: return .leading
        case .right: return .trailing
        case .automatic:
            switch value {
            case .number: return .trailing
            case .boolean, .error: return .center
            default: return .leading
            }
        }
    }

    private func header(_ text: String, _ width: CGFloat, _ height: CGFloat, active: Bool) -> some View {
        Text(verbatim: text).font(.caption.bold()).monospacedDigit().foregroundColor(ink)
            .frame(width: width, height: height)
            .background(active ? tint : Color(red: 0.95, green: 0.96, blue: 0.97))
            .overlay { Rectangle().strokeBorder(line, lineWidth: 0.5) }
    }

    private func navigation(_ x: SheetBand, _ y: SheetBand) -> some View {
        HStack(spacing: 5) {
            arrow("left", "Previous columns", x.previous, horizontal: true)
            arrow("right", "Next columns", x.next, horizontal: true)
            Spacer(minLength: 0)
            if let end = x.items.last, let last = y.items.last {
                Text(verbatim: "Through " + SheetAddress.columnName(end.id) + String(last.id))
                    .font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            arrow("up", "Previous rows", y.previous, horizontal: false)
            arrow("down", "Next rows", y.next, horizontal: false)
        }
        .frame(height: pager)
    }

    private func arrow(_ name: String, _ label: String, _ target: Int?, horizontal: Bool) -> some View {
        Button { turn(target, horizontal: horizontal) } label: {
            Image(systemName: "chevron." + name)
                .frame(width: 38, height: 33).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(target == nil)
        .accessibilityLabel(Text(verbatim: label)).accessibilityIdentifier("spreadsheet-page-\(name)")
    }

    private func turn(_ target: Int?, horizontal: Bool) {
        guard let target else { return }
        let row = horizontal ? viewport.row : target
        let column = horizontal ? target : viewport.column
        select(SheetAddress(row: row, column: column))
    }
}
#endif
