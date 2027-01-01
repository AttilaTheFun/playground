import Foundation

extension PowerPointReader {
    /// A merged cell occupies several grid slots but paints only at its origin.
    /// Keep row order so users can step through cells in reading order.
    func appendTable(_ table: OfficeXML, part: PowerPointPart, transform: OfficeXML?, origin: (Double, Double),
                     scale: (Double, Double), to slide: inout Slide) throws {
        let rows = table.children.filter { $0.name == "tr" }
        let columns = table[ppt: "tblGrid"]?.children.filter { $0.name == "gridCol" } ?? []
        guard !rows.isEmpty, !columns.isEmpty, let offset = transform?[ppt: "off"],
              let x = offset.points("x"), let y = offset.points("y") else {
            warn("A table without a grid or position was omitted.")
            return
        }
        // Even merged tables need a bounded occupancy grid on 32-bit targets.
        guard rows.count <= Deck.elementLimit, columns.count <= Deck.elementLimit else { throw DeckFailure.elements }
        let sizes = transform?[ppt: "ext"]
        func stops(_ parts: [OfficeXML], key: String, extent: Double?, factor: Double) throws -> [Double] {
            var result = [0.0], sum = 0.0
            for part in parts {
                guard let value = part.points(key), value > 0 else { throw DeckFailure.size }
                sum += value
                result.append(sum)
            }
            guard sum.isFinite else { throw DeckFailure.size }
            let length = (extent ?? sum) * factor
            return result.map { $0 / sum * length }
        }
        let xs = try stops(columns, key: "w", extent: sizes?.points("cx"), factor: scale.0)
        let ys = try stops(rows, key: "h", extent: sizes?.points("cy"), factor: scale.1)
        let angle = (transform?.number("rot") ?? 0) / 60_000
        let radians = angle * .pi / 180
        let c = cos(radians), s = sin(radians)
        let midX = xs[columns.count] / 2, midY = ys[rows.count] / 2
        let left = origin.0 + scale.0 * x, top = origin.1 + scale.1 * y
        let props = table[ppt: "tblPr"]
        let style = props?[ppt: "tableStyle"] ?? props?[ppt: "tableStyleId"].flatMap { tableStyles[$0.text] }
        warn("Tables became editable cell rectangles. Table behavior, padding and exact border styles were not preserved.")
        if style == nil && props?[ppt: "tableStyleId"] != nil {
            warn("Built-in table styles were approximated using the slide theme.")
        }
        if transform?.flag("flipH") == true || transform?.flag("flipV") == true {
            warn("Mirrored tables were imported without reflection.")
        }
        var occupied = [Bool](repeating: false, count: rows.count * columns.count)
        for (r, row) in rows.enumerated() {
            let cells = row.children.filter { $0.name == "tc" }
            guard cells.count == columns.count else { throw DeckFailure.size }
            for (k, cell) in cells.enumerated() {
                let slot = r * columns.count + k
                if occupied[slot] {
                    if let body = cell[ppt: "txBody"], body.children.contains(where: { !$0.paragraphText.isEmpty }) {
                        warn("Text in covered table cells was omitted.")
                    }
                    continue
                }
                let across = Int(cell.attributes["gridSpan"] ?? "1") ?? 0
                let down = Int(cell.attributes["rowSpan"] ?? "1") ?? 0
                guard across > 0, across <= columns.count - k, down > 0, down <= rows.count - r else {
                    throw DeckFailure.size
                }
                for i in r..<(r + down) {
                    for j in k..<(k + across) {
                        let index = i * columns.count + j
                        guard !occupied[index] else { throw DeckFailure.size }
                        occupied[index] = true
                    }
                }
                let width = xs[k + across] - xs[k], height = ys[r + down] - ys[r]
                let dx = xs[k] + width / 2 - midX, dy = ys[r] + height / 2 - midY
                var box = SlideElement(kind: .rectangle,
                    x: left + midX + dx * c - dy * s - width / 2,
                    y: top + midY + dx * s + dy * c - height / 2,
                    width: width, height: height, rotation: angle, fontSize: 18, font: theme.minor)
                let header = props?.flag("firstRow") == true
                let band = (r + (header ? 1 : 0)) % 2
                var keys = [String]()
                if header && r == 0 { keys.append("firstRow") }
                if props?.flag("lastRow") == true && r == rows.count - 1 { keys.append("lastRow") }
                if props?.flag("firstCol") == true && k == 0 { keys.append("firstCol") }
                if props?.flag("lastCol") == true && k == columns.count - 1 { keys.append("lastCol") }
                if props?.flag("bandRow") == true { keys.append(band == 0 ? "band1H" : "band2H") }
                if props?.flag("bandCol") == true { keys.append(k % 2 == 0 ? "band1V" : "band2V") }
                keys.append("wholeTbl")
                try formatCell(cell, part: part, styles: keys.compactMap { style?[ppt: $0] }, header: header && r == 0,
                               shaded: props?.flag("bandRow") == true && band == 0, box: &box)
                try add(box, to: &slide)
            }
        }
    }

    private func formatCell(_ cell: OfficeXML, part: PowerPointPart, styles: [OfficeXML], header: Bool,
                            shaded: Bool, box: inout SlideElement) throws {
        let properties = cell[ppt: "tcPr"]
        let text = styles.compactMap { $0[ppt: "tcTxStyle"] }
        let fills = styles.compactMap { $0[ppt: "tcStyle"]?[ppt: "fill"] }
        let white = theme["bg1"] ?? 0xFFFFFF
        let ink = theme["tx1"] ?? 0
        let accent = theme["accent1"] ?? 0x336CCB
        box.fill = header ? accent : shaded ? 0xE5EBF3 : white
        for fill in [properties].compactMap({ $0 }) + fills {
            if fill[ppt: "noFill"] != nil { box.fill = nil; break }
            if let rgb = paint(fill) { box.fill = rgb; break }
        }
        let edge = ["lnT", "lnB", "lnL", "lnR"].lazy.compactMap { properties?[ppt: $0] }.first
        if edge?[ppt: "noFill"] == nil {
            box.stroke = edge.flatMap(paint) ?? (box.fill == white ? 0x9AAABB : white)
            box.strokeWidth = edge?.points("w") ?? 0.75
        }
        box.bold = text.lazy.compactMap { $0.flag("b") }.first ?? header
        box.italic = text.lazy.compactMap { $0.flag("i") }.first ?? false
        let styleInk = text.lazy.compactMap { self.color($0) }.first
        let fill = box.fill ?? white
        let bright = ((fill >> 16) * 299 + ((fill >> 8) & 255) * 587 + (fill & 255) * 114) > 140_000
        let face = text.lazy.compactMap { $0[ppt: "fontRef"] }.first
        if let body = cell[ppt: "txBody"] {
            let anchor = properties?.attributes["anchor"] ?? body[ppt: "bodyPr"]?.attributes["anchor"]
            box.verticalAlignment = anchor == "b" ? .bottom : anchor == "t" ? .top : .center
            try readText(body, part: part, into: &box, defaults: [body[ppt: "lstStyle"]].compactMap { $0 },
                         font: face, baseInk: styleInk ?? (bright ? ink : 0xFFFFFF))
        }
    }
}
