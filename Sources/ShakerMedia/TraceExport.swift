import Foundation

public extension VectorImage {
    /// Preserve the editable quadratic curves and transparent holes in SVG.
    func svg() throws -> String {
        try validate()
        var svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="\(width)" height="\(height)" viewBox="0 0 \(width) \(height)" fill-rule="evenodd">

        """
        for path in paths {
            svg += "  <path fill=\"#\(traceHex(path.fill))\" d=\""
            for command in path.commands {
                switch command {
                case .move(let x, let y): svg += "M\(traceNumber(x)) \(traceNumber(y))"
                case .line(let x, let y): svg += "L\(traceNumber(x)) \(traceNumber(y))"
                case .quad(let cx, let cy, let x, let y):
                    svg += "Q\(traceNumber(cx)) \(traceNumber(cy)) \(traceNumber(x)) \(traceNumber(y))"
                case .close: svg += "Z"
                }
            }
            svg += "\"/>\n"
        }
        return svg + "</svg>\n"
    }

    /// Closed XY contours in millimeters with a lower-left origin. For one
    /// simple silhouette, divide each point by 1,000 for Mesh.extrude in meters.
    func contours(millimetersPerPixel scale: Double) throws -> [[SIMD2<Float>]] {
        guard (0.001...1_000).contains(scale) else { throw TraceFailure.scale }
        // A junction can be essential for adjacent colored paths but fall
        // exactly on a straight edge here. Remove intermediate points within
        // Float resolution so an extruder need not emit zero-area triangles.
        typealias Point = SIMD2<Double>
        let tolerance = 2 * Double(Float.ulpOfOne) * Double(max(width, height))
        func redundant(_ a: Point, _ b: Point, _ c: Point) -> Bool {
            let u = b - a, v = c - a
            let length = v.x * v.x + v.y * v.y
            let t = u.x * v.x + u.y * v.y
            let cross = u.x * v.y - u.y * v.x
            return length > 0 && t >= 0 && t <= length && cross * cross <= length * tolerance * tolerance
        }
        return try outlines().map { outline in
            var points = [Point]()
            for p in outline.points where points.last != p {
                while points.count >= 2 && redundant(points[points.count - 2], points[points.count - 1], p) {
                    points.removeLast()
                }
                points.append(p)
            }
            var first = 0
            while points.count - first > 2 {
                let last = points.count - 1
                if redundant(points[last], points[first], points[first + 1]) { first += 1 }
                else if redundant(points[last - 1], points[last], points[first]) { points.removeLast() }
                else { break }
            }
            guard points.count - first >= 3 else { throw TraceFailure.vector }
            return points[first...].map { SIMD2(Float($0.x * scale), Float((Double(height) - $0.y) * scale)) }
        }
    }

    /// One closed polyline per contour, including holes, in DXF drawing units.
    func dxf(millimetersPerPixel scale: Double) throws -> Data {
        let loops = try contours(millimetersPerPixel: scale)
        var text = "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1015\n9\n$INSUNITS\n70\n4\n0\nENDSEC\n"
        text += "0\nSECTION\n2\nENTITIES\n"
        for (i, loop) in loops.enumerated() {
            text += "0\nLWPOLYLINE\n5\n\(String(i + 256, radix: 16, uppercase: true))\n"
            text += "100\nAcDbEntity\n8\n0\n100\nAcDbPolyline\n90\n\(loop.count)\n70\n1\n"
            for point in loop { text += "10\n\(point.x)\n20\n\(point.y)\n" }
        }
        return Data((text + "0\nENDSEC\n0\nEOF\n").utf8)
    }
}
