import Foundation

/// Look for added background sound that a whole-file energy score can hide.
/// Measure diffuse energy separately in each octave so a pitched decay and
/// an equally loud wash of noise do not count as the same sound. This is
/// a diagnostic, not a model of hearing. A missing sound is checked by the
/// sample score, not by this one-sided measure.
public struct AddedNoise: Equatable, Sendable, Codable {
    /// One means no increase. A lower value indicates more added noise.
    public let score: Double
    /// Approximate start of the worst sustained increase, in seconds.
    public let start: Double
    public let duration: Double

    static let clean = Self(score: 1, start: 0, duration: 0)

    private struct Spectrum {
        var power = 0.0
        var floors: [Double]

        init(count: Int) {
            floors = Array(repeating: 0, count: count)
        }

        mutating func include(_ window: SpectralWindow, bands: [Range<Int>]) {
            power += window.energy(0..<(window.length / 2 + 1))
            for (i, band) in bands.enumerated() {
                // Reject the strongest half of each band, which can contain
                // loud harmonics. Compare the same statistic in both sounds.
                let bins = band.map { window.energy($0..<($0 + 1)) }.sorted()
                floors[i] += 2 * bins.prefix((bins.count + 1) / 2).reduce(0, +)
            }
        }
    }

    static func measure(_ input: PCMBuffer, _ output: PCMBuffer) throws -> Self {
        let rate = input.sampleRate
        var size = 64
        while size * 30 < rate { size *= 2 }
        let hop = Int((Double(rate) / 40).rounded())
        let centers = stride(from: 0, to: input.frameCount, by: hop)
        // Below 125 Hz the window has too few bins to estimate a noise floor.
        let frequencies = [125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000, 32_000, 64_000]
        let edges = frequencies.filter { $0 * 2 < rate }.map {
            Int((Double($0 * size) / Double(rate)).rounded())
        } + [size / 2 + 1]
        let bands = zip(edges, edges.dropFirst()).map { $0..<$1 }
        var window = SpectralWindow(size: size, padding: 1)

        func spectra(_ sound: PCMBuffer) throws -> [Spectrum] {
            let count = (sound.frameCount + hop - 1) / hop
            var result = Array(repeating: Spectrum(count: bands.count), count: count)
            for c in 0..<sound.channels {
                let signal = stride(from: c, to: sound.samples.count, by: sound.channels).map {
                    Double(sound.samples[$0]) / 32_768
                }
                for (i, center) in centers.enumerated() {
                    try Task.checkCancellation()
                    window.measure(signal, at: center)
                    result[i].include(window, bands: bands)
                }
            }
            return result
        }

        let before = try spectra(input)
        let after = try spectra(output)
        // Average over 300 ms, sliding by 25 ms. Shorter sounds get one
        // comparison. Regularize at 30 dB below the loudest reference frame
        // or -53 dBFS per channel to avoid amplifying quantization differences.
        let span = min(before.count, 12)
        let peak = before.reduce(0.0) { max($0, $1.power) }
        let floor = max(peak * 0.001, Double(input.channels) * 0.000_005)
        var worst = 0.0, at = 0
        for first in 0...(before.count - span) {
            let block = first..<(first + span)
            var excess = 0.0
            for b in bands.indices {
                let a = block.reduce(0.0) { $0 + before[$1].floors[b] }
                let y = block.reduce(0.0) { $0 + after[$1].floors[b] }
                let increase = max(0, sqrt(y) - sqrt(a))
                excess += increase * increase
            }
            let a = block.reduce(0.0) { $0 + before[$1].power }
            let y = block.reduce(0.0) { $0 + after[$1].power }
            let fraction = excess / (max(a, y) + floor * Double(span))
            if fraction > worst {
                worst = fraction
                at = first * hop
            }
        }
        guard worst > 0 else { return .clean }
        return Self(score: max(0, 1 - worst), start: Double(at) / Double(rate),
                    duration: Double(min(span * hop, input.frameCount - at)) / Double(rate))
    }
}
