import Foundation
import ShakerMedia
import Testing

/// One short note with a shared pitch bend. Each overtone fades at a
/// different rate and its amplitude pulses independently. A coarse fit can
/// follow the main pitch but miss the short pulses in the upper voices.
@Test func compactModulationKeepsTheMovingHarmonicsWithinBudget() throws {
    let rate = 32_000
    var samples = [Int16]()
    for i in 0..<(rate * 5 / 4) {
        let t = Double(i) / Double(rate) - 0.021
        guard t > 0, t < 0.46 else {
            samples.append(0)
            continue
        }
        let turn = 2 * Double.pi * t
        let vibrato = sin(6 * turn)
        var mix = 0.0
        for n in 1...10 {
            let k = Double(n)
            let pulse = 1 + 0.45 * cos((24 + k) * turn)
            let phase = k * (110 * turn + 0.05 * vibrato)
            mix += pulse * sin(phase + 0.2 * k) * exp(-(6 + 0.22 * k) * t)
        }
        let window = min(1, t * 120, (0.46 - t) * 20)
        samples.append(Int16((mix * window * 0.052 * 32_768).rounded()))
    }
    let input = try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
    let patch = try SpectralSound(analyzing: input, detail: .compact)
    let document = MediaDocument.audio(AudioRecipe(source: .synthesized(patch)))
    let source = try document.swiftSource()
    #expect(source.utf8.count <= samples.count / 5)
    let decoded = try MediaDocument(swiftSource: source)
    #expect(decoded == document)
    guard case .audio(let audio) = decoded else { throw MediaFailure.invalidSource }
    let output = try audio.render()
    #expect(output.samples.prefix(rate / 100).allSatisfy { $0 == 0 })
    #expect(output.samples.suffix(rate / 2).allSatisfy { $0 == 0 })
    let check = try SpectralComparison(original: input, reproduction: output)
    #expect(check.waveform.match > 0.99)
    #expect(check.waveform.addedNoise.score > 0.999)
    #expect(check.bandDifference < 0.02)
}
