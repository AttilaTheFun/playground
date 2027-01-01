#if canImport(ShakerMedia) && (os(WASI) || os(iOS) || os(macOS) || os(Linux))
import ShakerMedia
import SwiftUI

/// The roll displays the performance independently of instrument and tone.
struct TakeStrip: View {
    let notes: [InstrumentPerformance.Note]
    let openNotes: Set<Int>
    let position: Double
    let duration: Double
    let recording: Bool
    let active: Bool
    let short: Bool

    private var span: Double {
        if recording && active { return max(2, (position / 2).rounded(.up) * 2) }
        return max(0.2, duration)
    }

    var body: some View {
        GeometryReader { bounds in
            let size = bounds.size
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.085))
                if notes.isEmpty || (recording && !active) {
                    Text(recording ? "Play the first note to start" : (short ? "Record a phrase" : "Record a phrase to try it on other instruments"))
                        .font(.system(size: 13, weight: .medium)).foregroundColor(.secondary)
                        .multilineTextAlignment(.center).padding(.horizontal, 12)
                        .frame(width: size.width, height: size.height)
                } else {
                    ForEach(1..<8, id: \.self) { i in
                        Rectangle().fill(Color.secondary.opacity(i == 4 ? 0.2 : 0.1))
                            .frame(width: 1, height: size.height)
                            .position(x: size.width * CGFloat(i) / 8, y: size.height / 2)
                    }
                    let low = notes.map(\.pitch).min() ?? 60
                    let high = notes.map(\.pitch).max() ?? 72
                    let row = min(7, (size.height - 12) / CGFloat(high - low + 1))
                    let center = CGFloat(high + low) / 2
                    let scale = size.width / CGFloat(span)
                    ForEach(notes.indices, id: \.self) { index in
                        let note = notes[index]
                        let length = openNotes.contains(index) ? position - note.start : max(0.025, note.duration)
                        let width = max(2, CGFloat(length) * scale - 0.8)
                        Rectangle().fill(recording ? Color.red : Color.accentColor)
                            .frame(width: width, height: max(2, row - 0.8))
                            .position(x: CGFloat(note.start) * scale + width / 2,
                                      y: size.height / 2 + (center - CGFloat(note.pitch)) * row)
                    }
                    if active {
                        Rectangle().fill(Color.primary)
                            .frame(width: 2, height: size.height)
                            .position(x: max(1, min(size.width - 1, size.width * CGFloat(position / span))),
                                      y: size.height / 2)
                    }
                }
            }.clipped()
        }
        .frame(height: short ? 42 : 68)
        .accessibilityIdentifier("take-roll")
    }
}
#endif
