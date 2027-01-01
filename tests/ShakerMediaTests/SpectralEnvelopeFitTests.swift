import Foundation
import ShakerMedia
import Testing

/// A brief pulse with independently changing phase on closely spaced
/// resonances. The active region begins between grid points. At an odd
/// rate, trimming an envelope by time alone shifts the remaining cycles.
@Test(arguments: [31_997, 32_000])
func compactEnvelopesKeepCloseResonancesInPhaseWhenTrimmingQuietTails(rate: Int) throws {
    var samples = [Int16]()
    for frame in 0..<Int(Double(rate) * 0.72) {
        let t = Double(frame) / Double(rate) - 0.03
        guard t >= 0 else { samples.append(0); continue }
        var wave = 0.0
        for n in 1...6 {
            let k = Double(n)
            let frequency = 85.6 * k + 0.23 * k * k
            let level = 0.18 * exp(-(7 + k) * t) / sqrt(k)
            let phase = 2 * Double.pi * frequency * t + 0.8 * sin(2 * Double.pi * (7 + k) * t)
            wave += level * sin(phase)
        }
        let gain = min(1, t * 100, max(0, (0.34 - t) * 12))
        samples.append(Int16((wave * gain * 32_768).rounded()))
    }
    let input = try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
    let patch = try SpectralSound(analyzing: input, detail: .compact)
    let document = MediaDocument.audio(AudioRecipe(source: .synthesized(patch)))
    let text = try document.swiftSource()
    #expect(text.utf8.count <= samples.count / 5)
    let decoded = try MediaDocument(swiftSource: text)
    #expect(decoded == document)
    guard case .audio(let audio) = decoded else { throw MediaFailure.invalidSource }
    let output = try audio.render()
    #expect(output.samples.prefix(rate / 40).allSatisfy { $0 == 0 })
    #expect(output.samples.suffix(rate / 5).allSatisfy { $0 == 0 })
    #expect(try ReconstructionScore(original: input, reproduction: output).match > 0.99)
}
