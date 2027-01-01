import Foundation
import ShakerMedia
import Testing

/// Two brief, nonharmonic resonances over a longer decay. Their rise is
/// shorter than their fall, and shorter than a pitch-tracking window.
@Test(arguments: [SpectralSound.Detail.compact, .detailed])
func asymmetricImpactPreservesTheStrikeAndQuietLeadIn(detail: SpectralSound.Detail) throws {
    let rate = 44_100
    var samples = [Int16]()
    for frame in 0..<(rate / 2) {
        let t = Double(frame) / Double(rate) - 0.025
        let envelope = max(0, min(t / 0.0005, (0.0045 - t) / 0.004))
        let high = 0.17 * sin(2 * .pi * 13_343.27 * t - 0.78)
        let low = 0.23 * sin(2 * .pi * 5_940.17 * t + 0.47)
        let tail = t < 0 ? 0 : 0.09 * sin(2 * .pi * 2_217.351 * t) * exp(-18 * t)
        samples.append(Int16(((envelope * (high + low) + tail) * 32_768).rounded()))
    }

    let original = try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
    let model = try SpectralSound(analyzing: original, detail: detail)
    let source = try MediaDocument.audio(AudioRecipe(source: .synthesized(model))).swiftSource()
    if detail == .compact { #expect(source.utf8.count <= samples.count / 5) }
    let parsed = try MediaDocument(swiftSource: source)
    guard case .audio(let recipe) = parsed else { throw MediaFailure.invalidSource }
    let output = try recipe.render()
    #expect(output.samples.prefix(rate / 40).allSatisfy { $0 == 0 })
    let score = try ReconstructionScore(original: original, reproduction: output)
    #expect(score.score > 0.99)
}
