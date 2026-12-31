func drawFrame(_ run: Run) -> [Mark] {
    var marks: [Mark] = []
    for index in 0..<512 {
        let mark = draw(run, Float(index))
        if mark.kind == 0 { break }
        marks.append(mark)
    }
    return marks
}

#if canImport(SwiftUI)
import Foundation
import SwiftUI

/// A host for the same state, step function and drawing commands as the FTLS player.
public struct SlalomScene: View {
    @State private var run = Run(phase: 0, score: 0, x: 180, speed: 0, distance: 0, gate: 0, time: 0, flash: 0)
    @State private var steering: Float?

    public init() {}

    public var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / 360, geometry.size.height / 600)
            ZStack {
                Color(red: 0.09, green: 0.12, blue: 0.24)
                ZStack {
                    slope
                    if run.phase == 1 {
                        // A zero-distance drag owns the initial press. Install it
                        // only while skiing so Start and Try again own their taps.
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                                steering = Float(event.location.x / max(0.001, scale))
                            }.onEnded { _ in steering = nil })
                        VStack {
                            Text("Gates  \(Int(run.score))")
                                .font(.title2).bold().foregroundColor(.white)
                                .padding(12).background(Color.black.opacity(0.65)).cornerRadius(14)
                            Spacer()
                        }.padding().allowsHitTesting(false)
                    } else {
                        VStack(spacing: 14) {
                            Text(run.phase == 0 ? "Slalom" : "Gates  \(Int(run.score))")
                                .font(.largeTitle).bold()
                            Text("Drag to steer between the flags.")
                            Button(run.phase == 0 ? "Start" : "Try again") {
                                steering = nil
                                run = step(run, 0, 180, 2)
                            }.buttonStyle(.borderedProminent)
                        }.padding(20).foregroundColor(.white)
                            .background(Color.black.opacity(0.78)).cornerRadius(20)
                    }
                }
                .frame(width: 360 * scale, height: 600 * scale).clipped()
            }.frame(width: geometry.size.width, height: geometry.size.height)
        }
        .task(id: run.phase) {
            guard run.phase == 1 else { return }
            var last = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled && run.phase == 1 {
                do { try await Task.sleep(for: .milliseconds(8)) } catch { return }
                let now = ProcessInfo.processInfo.systemUptime
                let dt = Float(min(0.04, max(0, now - last)))
                run = step(run, dt, steering ?? 0, steering == nil ? 0 : 1)
                last = now
            }
        }
    }

    private var slope: some View {
        GeometryReader { geometry in
            let marks = drawFrame(run)
            ZStack {
                ForEach(0..<marks.count, id: \.self) { index in
                    let mark = marks[index]
                    let rgb = Int(mark.ink)
                    SlopeShape(mark: mark).fill(Color(
                        red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                        blue: Double(rgb & 255) / 255))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

private struct SlopeShape: Shape {
    let mark: Mark

    nonisolated func path(in rect: CGRect) -> Path {
        func point(_ x: Float, _ y: Float) -> CGPoint {
            CGPoint(x: rect.minX + CGFloat(x) * rect.width / 360,
                    y: rect.minY + CGFloat(y) * rect.height / 600)
        }
        var path = Path()
        let m = mark
        let p = point(m.x, m.y)
        let a = CGFloat(m.a) * rect.width / 360
        let b = CGFloat(m.b) * rect.height / 600
        switch m.kind {
        case 1:
            path.addRect(CGRect(x: p.x, y: p.y, width: a, height: b))
        case 2:
            path.addEllipse(in: CGRect(x: p.x - a, y: p.y - b, width: 2 * a, height: 2 * b))
        case 3:
            path.move(to: p)
            path.addLine(to: point(m.a, m.b))
            path.addLine(to: point(m.c, m.d))
            path.closeSubpath()
        default: break
        }
        return path
    }
}
#endif
