import ShakerMedia
import Testing

struct SteadyFitTests {
    @Test func nearbyTonesCanBeatWithoutAnAmplitudeEnvelope() throws {
        for (a, b) in [(389.0, 393.5), (533.17, 541.3), (212.7, 220.1)] {
            let input = try SpectralSound(sampleRate: 48_000, frames: 61_635, partials: [
                .init(frequency: a, gain: 0.37), .init(frequency: b, gain: 0.32, phase: 0.5)
            ]).render()
            let fit = try SpectralSound(analyzing: input)
            #expect(fit.partials.count == 2 && fit.noise.isEmpty)
            #expect(fit.partials.allSatisfy { $0.envelope.isEmpty && $0.pitch.isEmpty })
            #expect(try fit.render() == input)
        }
    }

    @Test func recoverSeparateStereoHarmonicsIncludingTheirPhase() throws {
        let input = try SpectralSound(sampleRate: 44_100, frames: 50_121, channels: 2, partials: [
            .init(frequency: 314.1, gain: 0.49, phase: -1.1),
            .init(frequency: 628.2, gain: 0.28, phase: 0.27),
            .init(frequency: 711.07, gain: 0.11, phase: 0.3),
            .init(frequency: 721.05, gain: 0.21, phase: 2.15, channel: 1),
        ]).render()
        let fit = try SpectralSound(analyzing: input, detail: .detailed)
        #expect(fit.partials.count == 4)
        let text = try MediaDocument.audio(.init(source: .synthesized(fit))).swiftSource()
        guard case .audio(let recipe) = try MediaDocument(swiftSource: text)
        else { Issue.record("Synth must be editable audio"); return }
        #expect(try recipe.render() == input)
        #expect(text.utf8.count < 1_000 && recipe.resourcePaths.isEmpty)

        // Never silently call an almost-identical recording an exact match.
        var changed = input.samples
        changed[4_761] -= 1
        let modified = try PCMBuffer(sampleRate: 44_100, channels: 2, samples: changed)
        let next = try SpectralSound(analyzing: modified)
        #expect(next != fit)
    }
}
