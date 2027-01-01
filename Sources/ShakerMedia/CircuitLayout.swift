import Foundation

extension CircuitDesign {
    /// Axis-aligned component envelopes, copper widths and a 0.25 mm
    /// inter-net gap. A routed pad has a 1 mm radius in the drawing.
    public var issues: [String] {
        var problems: [String] = []
        let parts = components, tracks = traces
        if Set(tracks.map { $0.name.uppercased() }).count != tracks.count {
            problems.append("Give each net a different name.")
        }
        for (index, part) in parts.enumerated() {
            let x = part.center.x, y = part.center.y
            if min(x, width - x) < part.width / 2 + 1 || min(y, height - y) < part.height / 2 + 1 {
                problems.append("Move \(part.part.rawValue) at least 1 mm inside the board.")
            }
            for other in parts.dropFirst(index + 1) {
                if abs(x - other.center.x) < (part.width + other.width) / 2 + 1 &&
                    abs(y - other.center.y) < (part.height + other.height) / 2 + 1 {
                    problems.append("Leave 1 mm between \(part.part.rawValue) and \(other.part.rawValue).")
                }
            }
        }
        let clearance = traceWidth / 2 + 0.25
        for (index, track) in tracks.enumerated() {
            if track.route.contains(where: { min($0.x, $0.y, width - $0.x, height - $0.y) < clearance }) {
                problems.append("Route \(track.name) inside the board edge.")
            }
            for other in tracks.dropFirst(index + 1) where touches(track, other) {
                problems.append("Separate \(track.name) and \(other.name) copper by at least 0.25 mm.")
            }
        }
        return problems
    }

    private func touches(_ a: Trace, _ b: Trace) -> Bool {
        // Endpoints are round pads. Include zero-length spans at both
        // ends so pad/track and pad/pad distances use the right radii.
        func spans(_ track: Trace) -> [(Point, Point, Double)] {
            var result = zip(track.route, track.route.dropFirst()).map { ($0.0, $0.1, traceWidth / 2) }
            if let first = track.route.first { result.append((first, first, 1)) }
            if let last = track.route.last { result.append((last, last, 1)) }
            return result
        }
        func gap(_ x: Double, _ y: Double, _ u: Double, _ v: Double) -> Double {
            max(0, max(min(x, y), min(u, v)) - min(max(x, y), max(u, v)))
        }
        let right = spans(b)
        for (p, q, r) in spans(a) {
            for (s, t, u) in right {
                let x = gap(p.x, q.x, s.x, t.x), y = gap(p.y, q.y, s.y, t.y)
                let minimum = r + u + 0.25
                if x * x + y * y < minimum * minimum { return true }
            }
        }
        return false
    }

    /// Portable review files, never a manufacturing package. Names and
    /// component values come from the validated, bounded layout schema.
    public var exports: [(name: String, data: Data)] {
        guard issues.isEmpty else { return [] }
        struct Net: Encodable {
            let name: String
            let pins: [String]
            let route: [[Double]]
        }
        struct Netlist: Encodable {
            let units = "mm"
            let width, height, traceWidth: Double
            let nets: [Net]
        }
        let netlist = Netlist(width: width, height: height, traceWidth: traceWidth, nets: traces.map {
            Net(name: $0.name, pins: [$0.from, $0.to], route: $0.route.map { [$0.x, $0.y] })
        })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        guard let nets = try? encoder.encode(netlist) else { return [] }
        let parts = components.map { component in
            [component.part.rawValue, component.part.title, component.value,
             String(Int(component.center.x)), String(Int(component.center.y))].joined(separator: ",")
        }
        let csv = (["Reference,Part,Value,X_mm,Y_mm"] + parts).joined(separator: "\r\n") + "\r\n"
        return [("Board.svg", Data(drawing.utf8)), ("Netlist.json", nets), ("Parts.csv", Data(csv.utf8))]
    }

    private var drawing: String {
        let w = Int(width), h = Int(height)
        var lines = [
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(w)mm\" height=\"\(h)mm\" viewBox=\"0 0 \(w) \(h)\">",
            "<title>Signal indicator · placement study in mm</title>",
            "<rect width=\"\(w)\" height=\"\(h)\" rx=\"1.5\" fill=\"#0c443d\"/>",
        ]
        for (track, tint) in zip(traces, ["#72e1ce", "#ffcd75", "#94baff"]) {
            let points = track.route.map { "\($0.x),\($0.y)" }.joined(separator: " ")
            lines.append("<polyline points=\"\(points)\" fill=\"none\" stroke=\"\(tint)\" stroke-width=\"\(traceWidth)\" stroke-linejoin=\"round\"><title>\(track.name) · \(track.from) to \(track.to)</title></polyline>")
        }
        for component in components {
            let left = component.center.x - component.width / 2
            let top = component.center.y - component.height / 2
            let horizontal = component.part == .resistor
            let side = component.center.x < width / 2 ? 5.2 : -5.2
            let x = component.center.x + (horizontal ? 0 : side)
            let y = horizontal ? (top >= 3 ? top - 0.7 : top + component.height + 1.8) : component.center.y + 0.6
            lines.append("<g><title>\(component.part.rawValue) · \(component.value)</title>")
            lines.append("<rect x=\"\(left)\" y=\"\(top)\" width=\"\(component.width)\" height=\"\(component.height)\" rx=\"0.65\" fill=\"none\" stroke=\"#c2e5d9\" stroke-width=\"0.18\"/>")
            for (offset, pad) in [component.first, component.second].enumerated() {
                lines.append("<circle cx=\"\(pad.x)\" cy=\"\(pad.y)\" r=\"0.73\" fill=\"#102821\" stroke=\"#ffcb83\" stroke-width=\"0.54\"/>")
                let mark = component.part == .led ? (offset == 0 ? "A" : "K") : String(offset + 1)
                let labelX = horizontal ? pad.x + (offset == 0 ? 2 : -2) : pad.x - 1.9
                lines.append("<text x=\"\(labelX)\" y=\"\(pad.y + 0.42)\" font-size=\"1.2\" fill=\"#d6efe4\" text-anchor=\"middle\">\(mark)</text>")
            }
            lines.append("<text x=\"\(x)\" y=\"\(y)\" font-size=\"1.65\" font-family=\"monospace\" text-anchor=\"middle\" fill=\"#ffffff\">\(component.part.rawValue)</text></g>")
        }
        return (lines + ["</svg>"]).joined(separator: "\n")
    }
}
