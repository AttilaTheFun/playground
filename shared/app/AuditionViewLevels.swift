#if canImport(ShakerMedia)
import ShakerMedia

/// Prepare the listening copies once per source. Neither the measurements
/// nor the samples here are used for scoring, editing, or saving audio.
struct AuditionLevels: Sendable {
    let playback: [PCMBuffer]
    let peaks: [Double]
    let note: String

    private struct Level {
        let rms: Double
        let peak: Double

        init(_ buffer: PCMBuffer) {
            var squares: Int64 = 0
            var high = 0
            for sample in buffer.samples {
                squares += Int64(sample) * Int64(sample)
                high = max(high, abs(Int(sample)))
            }
            rms = (Double(squares) / Double(buffer.samples.count)).squareRoot()
            peak = Double(high)
        }
    }

    init(_ buffers: [PCMBuffer]) {
        let levels = buffers.map(Level.init)
        let reference = levels.first?.rms ?? 0
        // Leave near-silence (below -60 dBFS) and extreme differences
        // unchanged. Limit corrections to roughly 12 dB in either direction.
        let eligible = levels.map { level in
            reference >= 33 && level.rms >= 33 && (0.25...4).contains(reference / level.rms)
        }
        // Aim for the input level. Reduce the common target only when a
        // version's crest factor would otherwise push its peak out of range.
        var target = reference
        for (index, level) in levels.enumerated() where eligible[index] {
            target = min(target, level.rms * Double(Int16.max) / level.peak)
        }
        let canMatch = eligible.filter { $0 }.count >= 2
        var matched = 0
        let prepared: [PCMBuffer] = buffers.enumerated().map { index, buffer in
            guard eligible[index], canMatch else { return buffer }
            let gain = target / levels[index].rms
            guard (0.25...4).contains(gain) else { return buffer }
            matched += 1
            guard gain != 1 else { return buffer }
            let samples = buffer.samples.map { Int16(clamping: Int((Double($0) * gain).rounded())) }
            return (try? PCMBuffer(sampleRate: buffer.sampleRate, channels: buffer.channels, samples: samples)) ?? buffer
        }
        playback = prepared
        // Keep one time reference when comparing versions. Scale only the drawing
        // so the quiet decay stays visible at the same time as the loud attack.
        let original = buffers.first?.peaks(columns: 512) ?? []
        if buffers.count > 1, let peak = original.max(), peak > 0 {
            peaks = original.map { ($0 / peak).squareRoot() }
        } else {
            peaks = original
        }
        if matched < 2 { note = "Original playback levels" }
        else if matched == buffers.count { note = "Level matched for playback only" }
        else { note = "Playback levels matched where possible" }
    }

    static func score(_ value: Double) -> String {
        percent(value) + " match"
    }

    static func percent(_ value: Double) -> String {
        let units = Int((min(1, max(0, value)) * 10_000).rounded(.down))
        let fraction = String(100 + units % 100).dropFirst()
        return "\(units / 100).\(fraction)%"
    }
}
#endif
