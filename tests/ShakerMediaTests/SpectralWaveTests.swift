import Foundation
import ShakerMedia
import Testing

struct SpectralWaveTests {
    @Test func oscillatorEdgesAndNegativePhase() throws {
        var model = SpectralSound(sampleRate: 8_000, frames: 80_000, partials: [
            .init(frequency: 1_000, gain: 0.5, wave: .square),
        ])
        let square: [Int16] = [16384, 16384, 16384, 16384, -16384, -16384, -16384, -16384]
        let triangle: [Int16] = [-16384, -8192, 0, 8192, 16384, 8192, 0, -8192]
        let pcm = try model.render()
        #expect(pcm.samples.starts(with: square))
        #expect(pcm.samples.suffix(8).elementsEqual(square))
        model.partials[0].wave = .triangle
        #expect(try model.render().samples.starts(with: triangle))
        model.partials[0].phase = -.pi / 2
        #expect(try model.render().samples.starts(with: [0, -8192, -16384, -8192]))
        model.partials[0].pitch = [.init(0, 2)]
        #expect(try model.render().samples.starts(with: [0, -16384, 0, 16384]))
    }

    @Test func recipeRetainsWavesButLeavesOldSineSyntaxUnchanged() throws {
        let partial = SpectralSound.Partial(frequency: 253.125, gain: 0.33,
                                            envelope: [.init(0, 0), .init(0.01, 1)])
        var model = SpectralSound(sampleRate: 24_000, frames: 240, partials: [partial])
        for wave in Waveform.allCases {
            model.partials[0].wave = wave
            let source = MediaDocument.audio(AudioRecipe(source: .synthesized(model)))
            let code = try source.swiftSource()
            #expect(code.contains("wave:") == (wave != .sine))
            #expect(try MediaDocument(swiftSource: code) == source)
            if wave == .square {
                let invalid = code.replacingOccurrences(of: ".square", with: "compute()")
                #expect(throws: MediaFailure.invalidSource) { try MediaDocument(swiftSource: invalid) }
            }
        }
    }
}
