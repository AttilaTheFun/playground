import Foundation
import ShakerMedia
import Testing

/// Two high resonances briefly change phase in opposite directions while
/// the body continues ringing. Include a quiet lead-in away from a hop edge.
@Test func aStrikePreservesRapidPhaseChangesAndRingingWithinItsBudget() throws {
    let rate = 32_000
    var samples = [Int16]()
    for frame in 0..<(rate * 2) {
        let t = Double(frame) / Double(rate) - 0.037
        guard t >= 0 else { samples.append(0); continue }
        let turn = 2 * Double.pi * t
        let angle = 2 * sin(turn * 87.5) * exp(-6 * t)
        let first = 0.17 * sin(3_972.3 * turn + angle) * exp(-9 * t)
        let second = 0.11 * sin(7_598.7 * turn - 1.1 * angle) * exp(-12 * t)
        let body = 0.09 * cos(712.65 * turn) * exp(-4 * t)
        let mix = (first + second + body) * min(1, t * 2_500)
        samples.append(Int16((mix * 32_768).rounded()))
    }
    let original = try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
    for detail in SpectralSound.Detail.allCases {
        let patch = try SpectralSound(analyzing: original, detail: detail)
        #expect(patch.partials.count <= detail.voices + 12)
        let document = MediaDocument.audio(AudioRecipe(source: .synthesized(patch)))
        let text = try document.swiftSource()
        #expect(text.utf8.count <= (detail == .compact ? samples.count / 5 : 131_072))
        guard case .audio(let audio) = try MediaDocument(swiftSource: text) else { throw MediaFailure.invalidSource }
        let output = try audio.render()
        #expect(output.samples.prefix(rate / 30).allSatisfy { $0 == 0 })
        #expect(try ReconstructionScore(original: original, reproduction: output).match > 0.99)
    }
}
