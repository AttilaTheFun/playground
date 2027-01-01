import Foundation

/// Two objective differences between equal-length sounds, before effects.
/// These are measurements of samples and band energy, not perceptual scores.
public struct SpectralComparison: Sendable, Equatable, Codable {
    /// RMS of the difference divided by the original RMS. A value of one
    /// means the error has as much power as the original. Zero is exact.
    public let relativeError: Double

    /// Sum of absolute energy differences across time, octave bands and
    /// channels, divided by the sum of both signals' energies. Zero to one.
    /// Ignore a steady DC offset here, but keep it in the raw RMS error.
    /// This is less sensitive to phase, especially for synthetic noise.
    public let bandDifference: Double

    public enum BandMatch: Sendable { case close, similar, loose }

    /// A guide to the energy distribution only. A close band match does not
    /// promise identical texture, pitch, timing or intelligibility.
    public var bandMatch: BandMatch {
        if bandDifference < 0.05 { return .close }
        if bandDifference < 0.15 { return .similar }
        return .loose
    }

    public init(original: PCMBuffer, reproduction: PCMBuffer) throws {
        guard original.sampleRate == reproduction.sampleRate,
              original.channels == reproduction.channels,
              original.frameCount == reproduction.frameCount else { throw MediaFailure.invalidAudio }
        let rate = original.sampleRate
        var size = 128
        while size * 40 < rate { size *= 2 }
        let bounds = [125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000, 32_000]
        let bins = [0] + bounds.filter { $0 * 2 < rate }.map { $0 * size / rate } + [size / 2 + 1]
        var before = SpectralWindow(size: size, padding: 1)
        var after = SpectralWindow(size: size, padding: 1)
        var difference = 0.0, combined = 0.0, error = 0.0, signal = 0.0
        for channel in 0..<original.channels {
            var a = [Double](), b = [Double]()
            a.reserveCapacity(original.frameCount)
            b.reserveCapacity(original.frameCount)
            for i in stride(from: channel, to: original.samples.count, by: original.channels) {
                let x = Double(original.samples[i]), y = Double(reproduction.samples[i])
                signal += x * x
                error += (x - y) * (x - y)
                a.append(x)
                b.append(y)
            }
            removeRecordingOffset(&a, rate: rate)
            removeRecordingOffset(&b, rate: rate)
            for frame in stride(from: 0, to: a.count + size / 2, by: size / 2) {
                try Task.checkCancellation()
                before.measure(a, at: frame)
                after.measure(b, at: frame)
                for i in 1..<bins.count {
                    let band = bins[i - 1]..<bins[i]
                    let x = before.energy(band), y = after.energy(band)
                    difference += abs(x - y)
                    combined += x + y
                }
            }
        }
        guard signal > 0, combined > 0 else { throw MediaFailure.silentAudio }
        relativeError = sqrt(error / signal)
        bandDifference = difference / combined
    }
}
