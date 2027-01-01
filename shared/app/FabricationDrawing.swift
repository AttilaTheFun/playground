#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerMedia
import SwiftUI

/// Orthographic projections of the same dimensions used for the cutting
/// outline. In the oblique view the far opening is visible only through the
/// intersection of the two projected ends of each bore.
struct FabricationDrawing: View {
    let plate: FabricationDesign
    let plan: Bool
    let angle: Double

    private let background = Color(red: 0.045, green: 0.095, blue: 0.15)
    private let accent = Color(red: 1, green: 0.78, blue: 0.33)

    var body: some View {
        GeometryReader { proxy in
            let view = PlateProjection(plate: plate, plan: plan, angle: angle, size: proxy.size)
            ZStack {
                background
                PlatePath(view.grid, closed: false).stroke(Color.white.opacity(0.09), lineWidth: 0.6)
                if !plan {
                    PlatePath(view.front).fill(Color(red: 0.06, green: 0.39, blue: 0.48))
                    PlatePath(view.side).fill(Color(red: 0.06, green: 0.26, blue: 0.34))
                }
                PlatePath([view.face]).fill(Color(red: 0.22, green: 0.74, blue: 0.76))
                PlatePath([view.face]).stroke(Color.white.opacity(0.8), lineWidth: 1)
                PlatePath(view.bores).fill(Color(red: 0.04, green: 0.24, blue: 0.3))
                PlatePath(view.openings).fill(background)
                PlatePath(view.bores).stroke(Color.white.opacity(0.85), lineWidth: 1)
                if plan {
                    PlatePath(view.dimensions, closed: false).stroke(accent, lineWidth: 1)
                    Text(fabricationNumber(plate[.width])).position(view.widthLabel)
                    Text(fabricationNumber(plate[.height])).position(view.heightLabel)
                }
            }
            .font(.caption.bold()).monospacedDigit().foregroundColor(accent)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .clipped().cornerRadius(12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(plan ? "Plate plan" : "Plate in 3D")
        .accessibilityValue(Text("\(fabricationNumber(plate[.width])) by \(fabricationNumber(plate[.height])) millimetres"))
    }
}

private struct PlatePath: Shape {
    let groups: [[CGPoint]]
    let closed: Bool

    init(_ groups: [[CGPoint]], closed: Bool = true) {
        self.groups = groups
        self.closed = closed
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for group in groups {
            guard let first = group.first else { continue }
            path.move(to: first)
            for p in group.dropFirst() { path.addLine(to: p) }
            if closed { path.closeSubpath() }
        }
        return path
    }
}

private struct PlateProjection {
    typealias Point = SIMD2<Double>
    var front: [[CGPoint]] = []
    var side: [[CGPoint]] = []
    var face: [CGPoint] = []
    var bores: [[CGPoint]] = []
    var openings: [[CGPoint]] = []
    var grid: [[CGPoint]] = []
    var dimensions: [[CGPoint]] = []
    var widthLabel = CGPoint.zero
    var heightLabel = CGPoint.zero

    init(plate: FabricationDesign, plan: Bool, angle: Double, size: CGSize) {
        let w = plate[.width], h = plate[.height], t = plate[.thickness]
        let turn = plan ? 0 : angle * .pi / 180
        let pitch = plan ? Double.pi / 2 : Double.pi / 4
        let x = Point(cos(turn), sin(turn)), y = Point(sin(turn), -cos(turn))
        let width = Double(size.width), height = Double(size.height)
        guard width > 0, height > 0, width.isFinite, height.isFinite else { return }
        let span = w * x.x + h * x.y
        let rise = (w * x.y + h * x.x) * sin(pitch) + t * cos(pitch)
        let scale = max(0.001, min((width - (plan ? 94 : 32)) / span, (height - (plan ? 72 : 32)) / rise))
        let cx = width / 2 + (plan ? 28.0 : 0)
        let cy = height / 2 + (plan ? 18.0 : 0)
        func project(_ point: Point, bottom: Bool = false) -> CGPoint {
            let delta = point - Point(w / 2, h / 2)
            let z = (bottom ? -0.5 : 0.5) * t
            let u = cx + (delta * x).sum() * scale
            let v = cy + ((delta * y).sum() * sin(pitch) - z * cos(pitch)) * scale
            return CGPoint(x: CGFloat(u), y: CGFloat(v))
        }
        for i in 1...max(1, Int(min(width / 22, 200))) {
            let x = CGFloat(i * 22)
            grid.append([CGPoint(x: x, y: 0), CGPoint(x: x, y: size.height)])
        }
        for i in 1...max(1, Int(min(height / 22, 200))) {
            let y = CGFloat(i * 22)
            grid.append([CGPoint(x: 0, y: y), CGPoint(x: size.width, y: y)])
        }

        let contour = plate.outline
        face = contour.map { project($0) }
        if !plan {
            // Only walls facing the viewer are exposed. Split the visible
            // contour into front and side runs for two distinct light levels.
            for i in contour.indices {
                let a = contour[i], b = contour[(i + 1) % contour.count]
                let p = project(a), q = project(b)
                guard p.x < q.x else { continue }
                let polygon = [p, q, project(b, bottom: true), project(a, bottom: true)]
                if abs(a.x - b.x) > abs(a.y - b.y) { front.append(polygon) }
                else { side.append(polygon) }
            }
        }
        let radius = plate[.holeDiameter] / 2
        let offset = plan ? 0 : t / tan(pitch)
        for center in plate.holeCenters {
            let circle = (0..<64).map { i -> CGPoint in
                let theta = Double(i) * .pi / 32
                return project(center + radius * Point(cos(theta), sin(theta)))
            }
            bores.append(circle)
            if plan {
                openings.append(circle)
                let p = project(center)
                let size = CGFloat(radius * scale + 3)
                dimensions.append([CGPoint(x: p.x - size, y: p.y), CGPoint(x: p.x + size, y: p.y)])
                dimensions.append([CGPoint(x: p.x, y: p.y - size), CGPoint(x: p.x, y: p.y + size)])
            } else if offset < 2 * radius {
                let half = acos(offset / (2 * radius))
                let arc = (0...32).map { i -> Point in
                    let theta = half * (Double(i) / 16 - 1)
                    return radius * (x * sin(theta) + y * cos(theta))
                }
                openings.append(arc.map { project(center + $0) } + arc.map { project(center - $0, bottom: true) })
            }
        }
        if plan {
            let top = project([0, h]), end = project([w, 0])
            let x = top.x - 14, y = top.y - 14
            dimensions += [
                [CGPoint(x: top.x, y: y), CGPoint(x: end.x, y: y)],
                [CGPoint(x: x, y: top.y), CGPoint(x: x, y: end.y)],
            ]
            for px in [top.x, end.x] {
                dimensions.append([CGPoint(x: px, y: y - 5), CGPoint(x: px, y: top.y - 2)])
                dimensions.append([CGPoint(x: px - 3, y: y + 3), CGPoint(x: px + 3, y: y - 3)])
            }
            for py in [top.y, end.y] {
                dimensions.append([CGPoint(x: x - 5, y: py), CGPoint(x: top.x - 2, y: py)])
                dimensions.append([CGPoint(x: x - 3, y: py + 3), CGPoint(x: x + 3, y: py - 3)])
            }
            widthLabel = CGPoint(x: (top.x + end.x) / 2, y: y - 15)
            heightLabel = CGPoint(x: x - 30, y: (top.y + end.y) / 2)
        }
    }
}
#endif
