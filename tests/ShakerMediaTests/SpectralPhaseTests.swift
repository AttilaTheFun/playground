import Foundation
import ShakerMedia
import Testing

struct SpectralPhaseTests {
    /// Evaluate the continuous signals independently of the oscillator.
    /// Both phase representations can cross the Int16 rounding threshold.
    @Test(arguments: [3.74, -4.18, Double.pi / 3, -Double.pi / 2])
    func initialPhaseInSteadyPairAndSweep(phase: Double) throws {
        let rate = 32_000
        var steady = [Int16](), sweep = [Int16]()
        for i in 0...(rate * 83 / 100) {
            let t = Double(i) / Double(rate)
            let x = 2 * Double.pi * 321.47 * t + phase
            let sum = 0.351 * sin(x) + 0.125 * sin(2 * Double.pi * 663.27 * t - phase)
            steady.append(Int16((sum * 32_768).rounded()))
            sweep.append(Int16((0.351 * sin(x + .pi * 81.5 * t * t) * 32_768).rounded()))
        }
        for (count, samples) in [(2, steady), (1, sweep)] {
            let input = try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
            let model = try SpectralSound(analyzing: input)
            #expect(model.partials.count == count && model.noise.isEmpty)
            #expect(try model.render() == input)
        }
    }
}
