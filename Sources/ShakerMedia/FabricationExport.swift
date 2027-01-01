import Foundation

private typealias Point = SIMD2<Double>
private typealias Vertex = SIMD3<Double>

public extension FabricationDesign {
    /// Binary STL uses millimetres by convention. The DXF declares millimetres
    /// and retains exact arcs and circles instead of sampling the STL edges.
    var exports: [(name: String, data: Data)] {
        [("MountingPlate.stl", stl()), ("MountingPlate.dxf", dxf())]
    }

    /// Counterclockwise outer contour, matching the tessellated STL.
    var outline: [SIMD2<Double>] {
        let a = self[.width] / 2, b = self[.height] / 2
        let arc = cornerArc
        let center = Point(a, b)
        return arc.map { center + $0 }
            + arc.reversed().map { center + Point(-$0.x, $0.y) }
            + arc.map { center - $0 }
            + arc.reversed().map { center + Point($0.x, -$0.y) }
    }
}

private extension FabricationDesign {
    // At the largest permitted radius (40 mm) the chord error is under 0.013 mm.
    static let quarter = 32

    /// The upper right quadrant uses the plate centre as its origin.
    var cornerArc: [Point] {
        let r = self[.cornerRadius], end = Point(self[.width] / 2, self[.height] / 2)
        if r == 0 { return [end] }
        return (0...Self.quarter).map { i in
            let angle = Double(i) * .pi / Double(2 * Self.quarter)
            return end - Point(r, r) + r * Point(cos(angle), sin(angle))
        }
    }

    func stl() -> Data {
        var mesh = PlateMesh(height: self[.thickness])
        let a = self[.width] / 2, b = self[.height] / 2, r = self[.holeDiameter] / 2
        let inset = self[.holeInset], center = Point(a, b)
        let arc = cornerArc
        let steps = Self.quarter
        let ring = (0..<(4 * steps)).map { i in
            let angle = Double(i) * .pi / Double(2 * steps)
            return center - Point(inset, inset) + r * Point(cos(angle), sin(angle))
        }
        // Mirror the same quarter four times. Each internal seam is one
        // shared edge. Only the exposed perimeter and the bores get walls.
        for sign: Point in [[1, 1], [-1, 1], [-1, -1], [1, -1]] {
            let reversed = sign.x != sign.y
            func transform(_ p: Point) -> Point { center + sign * p }
            func cap(_ p: Point, _ q: Point, _ t: Point) {
                mesh.cap(transform(p), transform(reversed ? t : q), transform(reversed ? q : t))
            }
            func wall(_ p: Point, _ q: Point) {
                mesh.wall(transform(reversed ? q : p), transform(reversed ? p : q))
            }
            let right = Point(a, 0), top = Point(0, b)
            let perimeter = [right] + arc + [top]
            for (p, q) in zip(perimeter, perimeter.dropFirst()) {
                wall(p, q)
                if r == 0 { cap(.zero, p, q) }
            }
            guard r > 0 else { continue }

            // Connect each straight edge to its nearest point on the bore.
            // The arcs between these cardinal points fan out to the corners.
            cap(.zero, right, ring[3 * steps])
            cap(right, arc[0], ring[0])
            cap(arc[arc.count - 1], top, ring[steps])
            cap(top, .zero, ring[2 * steps])
            for i in ring.indices {
                let p = ring[i], q = ring[(i + 1) % ring.count]
                wall(q, p)
                switch i / steps {
                case 0 where arc.count > 1:
                    cap(arc[i], arc[i + 1], p)
                    cap(arc[i + 1], q, p)
                case 0: cap(arc[0], q, p)
                case 1: cap(top, q, p)
                case 2: cap(.zero, q, p)
                default: cap(right, q, p)
                }
            }
        }
        return mesh.data()
    }

    func dxf() -> Data {
        let w = self[.width], h = self[.height], r = self[.cornerRadius]
        var text = "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1015\n9\n$INSUNITS\n70\n4\n0\nENDSEC\n"
        text += "0\nSECTION\n2\nENTITIES\n"
        var handle = 256
        func entity(_ name: String, _ kind: String) {
            text += "0\n\(name)\n5\n\(String(handle, radix: 16, uppercase: true))\n"
            text += "100\nAcDbEntity\n8\n0\n100\n\(kind)\n"
            handle += 1
        }
        func line(_ a: Point, _ b: Point) {
            entity("LINE", "AcDbLine")
            text += "10\n\(a.x)\n20\n\(a.y)\n30\n0\n11\n\(b.x)\n21\n\(b.y)\n31\n0\n"
        }
        func arc(_ x: Double, _ y: Double, _ start: Int) {
            guard r > 0 else { return }
            entity("ARC", "AcDbCircle")
            text += "10\n\(x)\n20\n\(y)\n30\n0\n40\n\(r)\n100\nAcDbArc\n50\n\(start)\n51\n\(start + 90)\n"
        }
        line([r, 0], [w - r, 0])
        arc(w - r, r, 270)
        line([w, r], [w, h - r])
        arc(w - r, h - r, 0)
        line([w - r, h], [r, h])
        arc(r, h - r, 90)
        line([0, h - r], [0, r])
        arc(r, r, 180)
        for center in holeCenters {
            entity("CIRCLE", "AcDbCircle")
            text += "10\n\(center.x)\n20\n\(center.y)\n30\n0\n40\n\(self[.holeDiameter] / 2)\n"
        }
        return Data((text + "0\nENDSEC\n0\nEOF\n").utf8)
    }
}

private struct PlateMesh {
    let height: Double
    private var records: [UInt8] = []

    init(height: Double) { self.height = height }

    mutating func cap(_ a: Point, _ b: Point, _ c: Point) {
        triangle(Vertex(a, height), Vertex(b, height), Vertex(c, height))
        triangle(Vertex(a, 0), Vertex(c, 0), Vertex(b, 0))
    }

    mutating func wall(_ a: Point, _ b: Point) {
        triangle(Vertex(a, 0), Vertex(b, 0), Vertex(b, height))
        triangle(Vertex(a, 0), Vertex(b, height), Vertex(a, height))
    }

    private mutating func triangle(_ a: Vertex, _ b: Vertex, _ c: Vertex) {
        let u = b - a, v = c - a
        let n = Vertex(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
        let length = (n * n).sum().squareRoot()
        for p in [n / length, a, b, c] {
            for value in [p.x, p.y, p.z] {
                records.put32(Int(Int32(bitPattern: Float(value).bitPattern)))
            }
        }
        records.put16(0)
    }

    func data() -> Data {
        var bytes = Array("Shaker mounting plate (mm)".utf8)
        bytes += Array(repeating: 0, count: 80 - bytes.count)
        bytes.put32(records.count / 50)
        bytes += records
        return Data(bytes)
    }
}
