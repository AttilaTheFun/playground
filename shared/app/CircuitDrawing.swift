#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerMedia
import SwiftUI

private typealias Board = CircuitDesign

/// In schematic mode the same topology always uses a tidy reference
/// placement. Only PCB mode maps a drag back into physical millimetres.
struct CircuitDrawing: View {
    let board: CircuitDesign
    let physical: Bool
    let selected: CircuitDesign.Part
    let gesture: (CircuitDesign.Part, Int, Int, Bool) -> Void

    static let tints = [
        Color(red: 0.32, green: 0.92, blue: 0.79),
        Color(red: 1, green: 0.73, blue: 0.29),
        Color(red: 0.51, green: 0.74, blue: 1),
    ]

    @State private var grabbed: Board.Component?
    private var layout: Board { physical ? board : Board() }
    private var lamp: Color {
        switch board.color {
        case "Red": .red
        case "Amber": .orange
        case "Blue": .cyan
        default: .green
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let scale = max(1, min((size.width - 12) / CGFloat(layout.width), (size.height - 12) / CGFloat(layout.height)))
            let width = CGFloat(layout.width) * scale
            let height = CGFloat(layout.height) * scale
            ZStack {
                Color(red: 0.047, green: 0.084, blue: 0.122)
                ZStack {
                    if physical {
                        RoundedRectangle(cornerRadius: scale * 1.5)
                            .fill(Color(red: 0.046, green: 0.258, blue: 0.236))
                    }
                    CircuitGrid(scale: scale).stroke(Color.white.opacity(0.09), lineWidth: 0.6)
                    ForEach(0..<3, id: \.self) { i in
                        CircuitTrace(points: layout.traces[i].route, scale: scale)
                            .stroke(Self.tints[i], lineWidth: physical ? max(1.4, CGFloat(board.traceWidth) * scale) : 2.5)
                    }
                    ForEach(layout.components, id: \.part) { part in
                        symbol(part, scale: scale)
                            .offset(x: CGFloat(part.center.x) * scale - width / 2,
                                    y: CGFloat(part.center.y) * scale - height / 2)
                        reference(part, scale: scale, width: width, height: height)
                    }
                }
                .frame(width: width, height: height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    update(event.startLocation, event.translation, scale: scale, ended: false)
                }.onEnded { event in
                    update(event.startLocation, event.translation, scale: scale, ended: true)
                })
            }
            .frame(width: size.width, height: size.height)
            .clipped().cornerRadius(12)
        }
    }

    private func reference(_ part: Board.Component, scale: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        let x = CGFloat(part.center.x) * scale
        let y = CGFloat(part.center.y) * scale
        let horizontal = part.part == .resistor
        let offset = CGFloat(part.width / 2) * scale + 20
        let side = x < width / 2 ? offset : -offset
        let edge = CGFloat(part.height / 2) * scale + 14
        let label = part.part.rawValue
            + (horizontal && !physical ? " · " + board.component(.resistor).value : "")
        return ZStack {
            Text(label).font(.caption.bold())
                .foregroundColor(selected == part.part ? .yellow : .white)
                .offset(x: horizontal ? 0 : side, y: horizontal ? (y > edge + 8 ? -edge : edge) : 0)
            if !horizontal && scale >= 5 {
                let input = part.part == .connector
                let lead = CGFloat(part.first.y - part.center.y) * scale
                let reach: CGFloat = !physical && !input ? 4.3 : CGFloat(part.width / 2)
                let pad = (side > 0 ? -1 : 1) * (reach * scale + 12)
                if x + pad > 6, x + pad < width - 6 {
                    Text(input ? "1" : "A").font(.caption).foregroundColor(.white.opacity(0.8))
                        .offset(x: pad, y: lead)
                    Text(input ? "2" : "K").font(.caption).foregroundColor(.white.opacity(0.8))
                        .offset(x: pad, y: -lead)
                }
            }
        }
        .offset(x: x - width / 2, y: y - height / 2)
    }

    private func update(_ start: CGPoint, _ delta: CGSize, scale: CGFloat, ended: Bool) {
        defer { if ended { grabbed = nil } }
        guard scale.isFinite, delta.width.isFinite, delta.height.isFinite else { return }
        let x = Double(start.x / scale), y = Double(start.y / scale)
        func distance(_ p: Board.Component) -> Double {
            let dx = x - p.center.x, dy = y - p.center.y
            return dx * dx + dy * dy
        }
        guard let part = grabbed ?? layout.components.min(by: { distance($0) < distance($1) }),
              distance(part) <= pow(max(22.0 / Double(scale), max(part.width, part.height) / 2 + 1), 2)
        else { return }
        if grabbed == nil { grabbed = part }
        let dx = physical ? Double(delta.width / scale) : 0
        let dy = physical ? Double(delta.height / scale) : 0
        let column = Int(min(layout.width, max(0, part.center.x + dx)).rounded())
        let row = Int(min(layout.height, max(0, part.center.y + dy)).rounded())
        gesture(part.part, column, row, ended)
    }

    private func symbol(_ part: Board.Component, scale: CGFloat) -> some View {
        let w = CGFloat(part.width) * scale, h = CGFloat(part.height) * scale
        let pad = max(5, 2 * scale)
        return ZStack {
            if selected == part.part {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.yellow, lineWidth: 2)
                    .frame(width: w + 6, height: h + 6)
            }
            if physical || part.part == .connector {
                RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.65), lineWidth: 1)
                    .frame(width: w, height: h)
                ForEach(0..<2, id: \.self) { pin in
                    let point = pin == 0 ? part.first : part.second
                    ZStack {
                        Circle().fill(Color(red: 1, green: 0.79, blue: 0.48))
                        Circle().fill(Color.black.opacity(0.78)).frame(width: pad * 0.5, height: pad * 0.5)
                    }
                    .frame(width: pad, height: pad)
                    .offset(x: CGFloat(point.x - part.center.x) * scale, y: CGFloat(point.y - part.center.y) * scale)
                }
            }
            if part.part == .resistor {
                if physical {
                    Rectangle().fill(Color.white.opacity(0.62)).frame(width: w * 0.63, height: 2)
                    RoundedRectangle(cornerRadius: 2).fill(Color(red: 0.92, green: 0.77, blue: 0.56))
                        .frame(width: w * 0.47, height: h * 0.56)
                    if scale > 7, (board.values["ohms"] ?? "").count <= Int(w * 0.05) {
                        Text(board.values["ohms"] ?? "").font(.caption.bold()).foregroundColor(.black)
                    }
                } else {
                    ResistorSymbol().stroke(Color.white, lineWidth: 2.3).frame(width: scale * 10, height: h)
                }
            } else if part.part == .led {
                if physical {
                    Circle().fill(lamp.opacity(0.58)).frame(width: w * 0.91, height: w * 0.91)
                    Circle().fill(lamp).frame(width: w * 0.36, height: w * 0.36)
                } else {
                    DiodeSymbol().stroke(lamp, lineWidth: 2.3).frame(width: w, height: h)
                }
            }
        }
        .frame(width: w, height: h)
    }
}

private struct CircuitGrid: Shape {
    let scale: CGFloat
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for x in stride(from: scale * 5, to: rect.width, by: scale * 5) {
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: rect.height))
        }
        for y in stride(from: scale * 5, to: rect.height, by: scale * 5) {
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: rect.width, y: y))
        }
        return path
    }
}

private struct CircuitTrace: Shape {
    let points: [Board.Point]
    let scale: CGFloat
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (i, value) in points.enumerated() {
            let point = CGPoint(x: CGFloat(value.x) * scale, y: CGFloat(value.y) * scale)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

private struct ResistorSymbol: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.midY))
        for n in 1...6 {
            path.addLine(to: CGPoint(x: rect.width * CGFloat(n) / 7, y: rect.height * (n.isMultiple(of: 2) ? 0.8 : 0.2)))
        }
        path.addLine(to: CGPoint(x: rect.width, y: rect.midY))
        return path
    }
}

private struct DiodeSymbol: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.width * x, y: rect.height * y) }
        path.move(to: point(0.2, 0.25))
        path.addLine(to: point(0.8, 0.25))
        path.addLine(to: point(0.5, 0.75))
        path.addLine(to: point(0.2, 0.25))
        path.move(to: point(0.2, 0.75))
        path.addLine(to: point(0.8, 0.75))
        for y: CGFloat in [0.45, 0.69] {
            path.move(to: point(0.84, y))
            path.addLine(to: point(1.19, y - 0.29))
            path.addLine(to: point(1.04, y - 0.29))
            path.move(to: point(1.19, y - 0.29))
            path.addLine(to: point(1.19, y - 0.14))
        }
        return path
    }
}
#endif
