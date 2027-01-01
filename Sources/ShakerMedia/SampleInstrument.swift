import Foundation

/// A single sampled instrument. The root pitch is the untransposed frequency
/// in the source. This can be an original sample or a rendered Swift patch.
public struct SampleInstrument: Sendable {
    public let buffer: PCMBuffer
    public let rootFrequency: Double
    public let loop: Range<Int>?
    public let gain: Double
    public var release: Double { loop == nil ? 0.32 : 0.09 }

    /// One-shot sounds need no loop. With sustain enabled, a note with no
    /// stable section still plays once. Quiet samples get limited makeup gain.
    public init(buffer: PCMBuffer, rootFrequency: Double, sustain: Bool = false) throws {
        guard (8...24_000).contains(rootFrequency) else { throw MediaFailure.invalidAudio }
        self.rootFrequency = rootFrequency
        if sustain, let cycle = try? SustainLoop(buffer: buffer, hertz: rootFrequency) {
            self.buffer = cycle.buffer
            let rate = Double(buffer.sampleRate)
            loop = Int((cycle.start * rate).rounded())..<Int((cycle.end * rate).rounded())
        } else {
            self.buffer = buffer
            loop = nil
        }
        let peak = self.buffer.samples.reduce(1) { max($0, abs(Int($1))) }
        gain = min(12, 0.35 * 32_768 / Double(peak))
    }

    public static func frequency(of pitch: Int) -> Double {
        440 * pow(2, (Double(pitch) - 69) / 12)
    }

    /// Estimate the root of a single note. Mixed or noisy recordings may
    /// have no clear pitch. A manually chosen root can always replace it.
    public static func estimatePitch(in buffer: PCMBuffer) -> Double? {
        let rate = buffer.sampleRate, channels = buffer.channels
        let length = rate * 3 / 100
        guard buffer.frameCount >= length else { return nil }

        // Find an attack in either channel without cancelling out-of-phase
        // signals or following the slow DC drift of a close microphone.
        var peak = 0.0, frame = 0, channel = 0
        for start in stride(from: 1, to: buffer.frameCount, by: length) {
            let end = min(buffer.frameCount, start + length)
            for c in 0..<channels {
                var energy = 0.0
                for i in start..<end {
                    let difference = Double(buffer.samples[i * channels + c])
                        - Double(buffer.samples[(i - 1) * channels + c])
                    energy += difference * difference
                }
                if energy > peak {
                    peak = energy
                    channel = c
                    frame = start
                }
            }
        }
        guard peak > 0 else { return nil }

        // Compare the body to the early attack. A struck instrument may
        // initially be dominated by partials well above its musical pitch.
        var size = 512
        while size * 12 < rate { size *= 2 }
        var window = SpectralWindow(size: size, padding: 2)
        let from = min(max(0, buffer.frameCount - size), frame)
        let to = min(buffer.frameCount, from + size * 3)
        var samples = (from..<to).map { Double(buffer.samples[$0 * channels + channel]) }
        let mean = samples.reduce(0, +) / Double(samples.count)
        for i in samples.indices { samples[i] -= mean }
        var peaks = [SpectralWindow.Peak]()
        for offset in stride(from: min(size, samples.count) / 2, to: samples.count, by: size * 3 / 4) {
            window.measure(samples, at: offset)
            let partials = window.peaks(rate: Double(rate), floor: 1, limit: 16)
            for partial in partials where partial.frequency >= 35 && partial.fraction >= 0.008 {
                peaks.append(partial)
            }
        }
        guard !peaks.isEmpty else { return nil }
        return pitch(peaks)
    }

    private static func pitch(_ peaks: [SpectralWindow.Peak]) -> Double? {
        var best = 0.0, root: Double?
        for partial in peaks {
            for divisor in 1...10 {
                let candidate = partial.frequency / Double(divisor)
                guard (25...6_000).contains(candidate) else { continue }
                var weight = 0.0, frequency = 0.0, strength = 0.0
                var orders: UInt16 = 0
                for peak in peaks {
                    let multiple = (peak.frequency / candidate).rounded()
                    guard (1...10).contains(multiple) else { continue }
                    let f = peak.frequency / multiple
                    let error = abs(f - candidate) / candidate
                    guard error < 0.025 else { continue }
                    orders |= 1 << Int(multiple)
                    // Ignore isolated low rumble or very bright, inharmonic
                    // ringing when choosing between two plausible notes.
                    let band = min(1, peak.frequency / 125, 2_400 / peak.frequency)
                    let w = sqrt(peak.fraction) * (1 - error / 0.025) / pow(multiple, 0.22)
                    strength += w * band
                    weight += w
                    frequency += f * w
                }
                guard (orders & 2 != 0 || orders.nonzeroBitCount >= 2), weight >= 0.55 else { continue }
                if strength > best {
                    best = strength
                    root = frequency / weight
                }
            }
        }
        return root
    }
}
