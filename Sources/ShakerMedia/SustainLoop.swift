import Foundation

/// A playable sustain for one pitched sample. Play from zero, repeat the
/// half-open interval in seconds and fade the voice while it is still looping.
/// Only the crossfade before the loop end differs from the original samples.
public struct SustainLoop: Sendable {
    public let buffer: PCMBuffer
    public let start: Double
    public let end: Double

    /// Use the sample's untransposed frequency. A short, silent or poorly
    /// matched note throws so the caller can fall back to one-shot playback.
    public init(buffer: PCMBuffer, hertz: Double) throws {
        let rate = Double(buffer.sampleRate)
        guard (40...rate / 4).contains(hertz) else { throw MediaFailure.invalidAudio }
        let search = Search(input: buffer, period: rate / hertz)
        let (head, tail) = try search.match()
        var samples = buffer.samples
        for i in 0..<search.fade {
            let amount = 0.5 - 0.5 * cos(.pi * Double(i) / Double(search.fade - 1))
            for c in 0..<buffer.channels {
                let a = (head + i) * buffer.channels + c
                let b = (tail + i) * buffer.channels + c
                let value = Double(samples[b]) * (1 - amount) + Double(samples[a]) * amount
                samples[b] = Int16(clamping: Int(value.rounded()))
            }
        }
        self.buffer = try PCMBuffer(sampleRate: buffer.sampleRate, channels: buffer.channels, samples: samples)
        // The last blended frame is exactly the frame preceding start.
        start = Double(head + search.fade) / rate
        end = Double(tail + search.fade) / rate
    }

    private struct Search {
        let input: PCMBuffer
        let period: Double
        let fade: Int

        init(input: PCMBuffer, period: Double) {
            self.input = input
            self.period = period
            let rate = input.sampleRate
            fade = max(rate / 100, min(rate / 60, Int((period * 3).rounded())))
        }

        /// Compare both channels in phase. A mono sum could cancel entirely.
        func mismatch(_ a: Int, _ b: Int, step: Int) -> Double {
            var error = 0.0, energy = 0.0
            for i in stride(from: 0, to: fade, by: step) {
                for c in 0..<input.channels {
                    let x = Double(input.samples[(a + i) * input.channels + c])
                    let y = Double(input.samples[(b + i) * input.channels + c])
                    error += (x - y) * (x - y)
                    energy += x * x + y * y
                }
            }
            return energy == 0 ? 1 : error / energy
        }

        func match() throws -> (Int, Int) {
            // Inspect only the first half second. Preserve the attack and
            // try 35–130 ms loops in the strongest, most even part of the note.
            let rate = input.sampleRate
            let last = min(input.frameCount, rate / 2) - fade
            let hop = rate / 400, minimum = rate * 35 / 1000, maximum = rate * 130 / 1000
            let first = rate * 35 / 1000
            guard last >= first + minimum else { throw MediaFailure.shortAudio }
            // A constant bias repeats perfectly but is not a musical note.
            let start = first * input.channels, end = (last + fade) * input.channels
            guard (start..<end).contains(where: { input.samples[$0] != input.samples[$0 % input.channels + start] })
            else { throw MediaFailure.silentAudio }
            let levels = stride(from: first, through: last, by: hop).map { start in
                let range = start * input.channels..<(start + fade) * input.channels
                return input.samples[range].reduce(0.0) { $0 + Double($1) * Double($1) }
            }
            guard let peak = levels.max(), peak > 0 else { throw MediaFailure.silentAudio }
            var best = Double.infinity, head = 0, tail = 0
            for i in levels.indices {
                let a = first + i * hop
                var low = levels[i], high = low
                for j in (i + 1)..<levels.count {
                    low = min(low, levels[j])
                    high = max(high, levels[j])
                    let span = (j - i) * hop
                    if span > maximum || low < peak * 0.25 { break }
                    guard span >= minimum else { continue }
                    // Prefer longer loops, but only when the quieter windows
                    // remain close to the loudest one across the entire span.
                    let cost = 0.25 * (1 - low / peak) + 0.95 * (1 - low / high)
                        + 0.30 * (1 - Double(span) / Double(maximum))
                    guard cost < best else { continue }
                    let cycles = (Double(span) / period).rounded()
                    // Allow a quarter cycle of drift around whole periods.
                    for offset in -4...4 {
                        let length = Int(((cycles + Double(offset) / 16) * period).rounded())
                        guard (minimum...maximum).contains(length), a + length <= last else { continue }
                        let score = cost + mismatch(a, a + length, step: max(1, fade / 48))
                        if score < best {
                            best = score
                            head = a
                            tail = a + length
                        }
                    }
                }
            }
            guard best.isFinite else { throw MediaFailure.invalidSpectrum }
            // Refine the winning lag at sample resolution before blending.
            let radius = max(1, Int((period / 16).rounded()))
            var loss = Double.infinity
            for b in max(head + minimum, tail - radius)...min(last, head + maximum, tail + radius) {
                let error = mismatch(head, b, step: 1)
                if error < loss {
                    tail = b
                    loss = error
                }
            }
            guard loss < 0.35 else { throw MediaFailure.invalidSpectrum }
            return (head, tail)
        }
    }
}
