import Foundation

/// A phase-sensitive reconstruction measurement on the decoded PCM grid.
/// Every channel and sample is compared. There is no alignment, gain
/// adjustment, fitted delay, resampling or removal of quiet sections.
public struct ReconstructionScore: Equatable, Sendable, Codable {
    public let sampleRate: Int
    public let frames: Int
    public let channels: Int
    public let differentSamples: Int
    public let peakAbsoluteError: Int
    public let originalEnergy: Int64
    public let errorEnergy: Int64
    /// The fraction of reference energy left after subtracting the squared
    /// error, floored at zero. Silence matches only identical silence.
    public let score: Double
    /// Check integers for a perfect reconstruction, never a rounded score.
    public let exact: Bool
    /// Ordinary signal to error ratio, without fitting the reproduction.
    /// Nil when the reference or error has zero energy.
    public let decibels: Double?
    /// The worst sustained increase in the background of an octave band.
    public let addedNoise: AddedNoise
    /// Both the sample comparison and the added-noise check must pass.
    public let match: Double

    public init(originalWAV: Data, reproductionWAV: Data) throws {
        try self.init(original: PCMBuffer(wav: originalWAV), reproduction: PCMBuffer(wav: reproductionWAV))
    }

    public init(original: PCMBuffer, reproduction: PCMBuffer) throws {
        guard original.sampleRate == reproduction.sampleRate,
              original.channels == reproduction.channels,
              original.frameCount == reproduction.frameCount else { throw MediaFailure.invalidAudio }
        sampleRate = original.sampleRate
        frames = original.frameCount
        channels = original.channels
        // Even the worst case fits Int64 under PCMBuffer's 1.2M sample cap.
        var signal: Int64 = 0, residual: Int64 = 0
        var differences = 0, largest = 0
        for i in original.samples.indices {
            let x = Int64(original.samples[i])
            let delta = x - Int64(reproduction.samples[i])
            signal += x * x
            residual += delta * delta
            if delta != 0 { differences += 1 }
            largest = max(largest, Int(abs(delta)))
        }
        originalEnergy = signal
        errorEnergy = residual
        differentSamples = differences
        peakAbsoluteError = largest
        exact = differences == 0
        if signal == 0 {
            score = exact ? 1 : 0
        } else {
            score = max(0, 1 - Double(residual) / Double(signal))
        }
        decibels = signal > 0 && residual > 0 ? 10 * log10(Double(signal) / Double(residual)) : nil
        addedNoise = differences == 0 ? .clean : try AddedNoise.measure(original, reproduction)
        match = min(score, addedNoise.score)
    }
}
