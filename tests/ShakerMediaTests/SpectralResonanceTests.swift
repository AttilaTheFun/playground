import Foundation
import ShakerMedia
import Testing

/// Two nearby bass tones beat faster than a single sustained envelope.
@Test func beatingBassFitsSparseCurvesAndPreservesTheLeadIn() throws {
    let rate = 24_000
    var samples = [Int16]()
    for frame in 0..<(2 * rate) {
        let t = Double(frame) / Double(rate) - 0.05
        let ramp = max(0, min(t / 0.01, 1, (1.75 - t) * 10))
        let a = 0.37 * sin(2 * .pi * 37 * t)
        let b = 0.23 * cos(2 * .pi * 44 * t)
        let upper = 0.13 * cos(2 * .pi * 111 * t)
        samples.append(Int16((32_768 * ramp * (a + b + upper) * exp(-t)).rounded()))
    }
    let original = try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
    let patch = try SpectralSound(analyzing: original, detail: .compact)
    let source = try MediaDocument.audio(AudioRecipe(source: .synthesized(patch))).swiftSource()
    #expect(source.utf8.count <= samples.count / 5)
    guard case .audio(let recipe) = try MediaDocument(swiftSource: source) else { throw MediaFailure.invalidSource }
    let pcm = try recipe.render()
    #expect(pcm.samples.prefix(rate / 20).allSatisfy { $0 == 0 })
    #expect(try ReconstructionScore(original: original, reproduction: pcm).score > 0.98)
}

@Test func phaseInversionIsAllowedOnOscillatorEnvelopesOnly() throws {
    let curve = [SpectralSound.Point(0, -1), .init(0.05, -1)]
    var sound = SpectralSound(sampleRate: 16_000, frames: 800,
                              partials: [.init(frequency: 500, gain: 0.25, envelope: curve)])
    let inverted = try sound.render()
    sound.partials[0].envelope = []
    let positive = try sound.render()
    #expect(inverted.samples == positive.samples.map { -$0 })
    sound.noise = [.init(low: 100, high: 500, gain: 0.1, envelope: curve)]
    #expect(throws: MediaFailure.invalidSpectrum) { try sound.validate() }
    sound.noise = []
    sound.partials[0].envelope = [.init(0, -1.01), .init(0.05, 1)]
    #expect(throws: MediaFailure.invalidSpectrum) { try sound.validate() }
}
