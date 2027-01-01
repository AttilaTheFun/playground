import Foundation
import ShakerMedia
import Testing

/// Four quiet, short resonances under a much louder decay. A whole-note
/// energy comparison alone would miss even the complete loss of these tones.
@Test(arguments: [22_050, 44_100])
func upperStrikeResonancesKeepTheirTimingAndPhase(rate: Int) throws {
    typealias Tone = SpectralSound.Partial
    let decay = SpectralSound.curve([
        0.0: 0, 0.007: 0.7, 0.02: 1, 0.045: 0.71, 0.09: 0.6, 0.15: 0.23, 0.29: 0.1, 0.72: 0.015, 1.0: 0,
    ])
    let gains = [0.321, 0.214, 0.109, 0.072, 0.046]
    let body = [240.21, 496.3, 739.7, 1033.2, 1303.6].enumerated().map { i, hz in
        Tone(frequency: hz, gain: gains[i], phase: Double(i) * 0.71, envelope: decay)
    }
    let strikes = [3277.2, 4927.5, 6562.3, 7510.2].enumerated().map { i, hz in
        let start = (rate == 22_050 ? 0.026 : 0.006) + 0.0043 * Double(i)
        let shape = SpectralSound.curve([start: 0, start + 0.009: 1, start + 0.032: 0])
        return Tone(frequency: hz, gain: 0.004, phase: 1.53 + Double(i), envelope: shape)
    }
    func audio(_ tones: [Tone]) throws -> PCMBuffer {
        try SpectralSound(sampleRate: rate, frames: rate * 2, channels: 1, partials: tones).render()
    }
    let original = try audio(body + strikes)
    for detail in [SpectralSound.Detail.compact, .detailed] {
        let patch = try SpectralSound(analyzing: original, detail: detail)
        #expect(patch.partials.count <= detail.voices + 12)
        let document = MediaDocument.audio(AudioRecipe(source: .synthesized(patch)))
        let text = try document.swiftSource()
        #expect(text.utf8.count <= (detail == .compact ? original.samples.count / 5 : 131_072))
        guard case .audio(let recipe) = try MediaDocument(swiftSource: text) else { throw MediaFailure.invalidSource }
        let output = try recipe.render()
        for strike in strikes {
            let reference = try audio([strike])
            var target = 0.0, difference = 0.0
            for i in 0..<(rate / 10) {
                let weight = Double(reference.samples[i])
                let input = Double(original.samples[i])
                target += weight * input
                difference += weight * (Double(output.samples[i]) - input)
            }
            #expect(abs(difference) < 0.15 * target)
        }
    }
}
