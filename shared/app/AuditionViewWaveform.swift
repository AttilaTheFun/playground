#if canImport(ShakerMedia)
import ShakerMedia
import SwiftUI

@MainActor struct AuditionWaveform: View {
    let transport: AuditionTransport
    let peaks: [Double]
    let select: (Int, Int) -> Void
    let move: (Int) -> Void

    @GestureState private var drag: AuditionTransport?

    private var display: AuditionTransport { drag ?? transport }

    private func time(_ frame: Int) -> String {
        let ms = Int64(frame) * 1_000 / Int64(transport.sampleRate)
        let fraction = String(1_000 + ms % 1_000).dropFirst()
        return "\(ms / 1_000).\(fraction)"
    }

    private var position: String { "\(time(display.playhead)) / \(time(transport.frameCount)) s" }

    private var region: String {
        if let selection = display.selection {
            return "Loop \(time(selection.lowerBound))–\(time(selection.upperBound)) s"
        }
        return "Tap to seek · Drag to loop"
    }

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let height = max(1, proxy.size.height)
                let scale = width / CGFloat(transport.frameCount)
                let head = min(width - 1, max(1, CGFloat(display.playhead) * scale))
                ZStack(alignment: .topLeading) {
                    Color.secondary.opacity(0.08)
                    Rectangle().fill(Color.secondary.opacity(0.24)).frame(width: width, height: 1)
                        .position(x: width / 2, y: height / 2)
                    AuditionPeaks(peaks: peaks)
                        .fill(Color.accentColor).frame(width: width, height: height * 0.88)
                        .position(x: width / 2, y: height / 2)
                    if let loop = display.selection {
                        let left = CGFloat(loop.lowerBound) * scale
                        let size = max(2, CGFloat(loop.count) * scale)
                        Rectangle().fill(Color.accentColor.opacity(0.22))
                            .overlay { Rectangle().stroke(Color.accentColor, lineWidth: 1) }
                            .frame(width: size, height: height)
                            .position(x: left + size / 2, y: height / 2)
                    }
                    Rectangle().fill(Color.primary)
                        .frame(width: 2, height: height)
                        .position(x: head, y: height / 2)
                    Circle().fill(Color.primary)
                        .frame(width: 7, height: 7)
                        .position(x: min(width - 4, max(4, head)), y: 5)
                }
                .frame(width: width, height: height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($drag) { event, state, _ in
                        let (a, b) = region(event, width: width)
                        var preview = transport
                        preview.select(from: a, to: b)
                        state = preview
                    }
                    .onEnded { event in
                        let (a, b) = region(event, width: width)
                        select(a, b)
                    })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Audio waveform")
                .accessibilityValue(Text(verbatim: position + ", " + region))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: move(1)
                    case .decrement: move(-1)
                    @unknown default: break
                    }
                }
                .accessibilityIdentifier("audition-waveform")
            }
            .frame(height: 84)
            HStack(spacing: 5) {
                Text(verbatim: position).accessibilityIdentifier("audition-position")
                Spacer(minLength: 0)
                Text(verbatim: region).accessibilityIdentifier("audition-loop")
            }
            .font(.caption).monospacedDigit().foregroundColor(.secondary)
            .lineLimit(1).minimumScaleFactor(0.75)
        }
    }

    private func region(_ event: DragGesture.Value, width: CGFloat) -> (Int, Int) {
        func frame(_ x: CGFloat) -> Int {
            guard width.isFinite, x.isFinite else { return transport.playhead }
            let fraction = min(1, max(0, x / width))
            return Int((fraction * CGFloat(transport.frameCount)).rounded())
        }
        let a = frame(event.startLocation.x)
        return (a, abs(event.translation.width) < 2 ? a : frame(event.location.x))
    }
}

private struct AuditionPeaks: Shape {
    let peaks: [Double]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step = rect.width / CGFloat(max(peaks.count, 1))
        for (i, peak) in peaks.enumerated() {
            let height = rect.height * CGFloat(peak)
            path.addRect(CGRect(x: rect.minX + CGFloat(i) * step, y: rect.midY - height / 2,
                               width: step, height: height))
        }
        return path
    }
}
#endif
