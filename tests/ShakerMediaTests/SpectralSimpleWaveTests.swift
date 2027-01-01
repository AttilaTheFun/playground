import Foundation
import ShakerMedia
import Testing

struct SpectralSimpleWaveTests {
    private func recovered(_ source: PCMBuffer) throws -> SpectralSound {
        let result = try #require(try SpectralSound.simpleWave(source))
        #expect(result.noise.isEmpty)
        #expect(result.partials.count == source.channels)
        #expect(result.partials.allSatisfy { $0.pitch.isEmpty && $0.envelope.count <= 4 })
        let document = MediaDocument.audio(AudioRecipe(source: .synthesized(result)))
        let code = try document.swiftSource()
        #expect(code.utf8.count < 2048)
        #expect(!code.contains("base64"))
        guard case .audio(let parsed) = try MediaDocument(swiftSource: code) else {
            throw MediaFailure.invalidSource
        }
        let rendered = try parsed.render()
        #expect(try ReconstructionScore(original: source, reproduction: rendered).exact)
        return result
    }

    @Test func blindWAVAnalysisRecognizesAllThreeOscillators() throws {
        for wave in Waveform.allCases {
            for frequency in [78.125, 347.83, 1_672.85, 5_512.5] {
                let input = try AudioInput.tone(frequency: frequency, duration: 0.287, wave: wave).render([])
                let model = try recovered(PCMBuffer(wav: input.wav()))
                let voice = try #require(model.partials.first)
                #expect(voice.wave == wave)
                #expect(abs(voice.frequency - frequency) < 0.1)
                #expect(voice.gain == 0.25)
            }
        }
    }

    @Test func briefClipsWithLittleSustain() throws {
        for wave in Waveform.allCases {
            for hz in [30.0, 72.0, 101.0, 7020.259] {
                let tone = AudioInput.tone(frequency: hz, duration: 0.01, wave: wave)
                _ = try recovered(tone.render([]))
            }
        }
    }

    /// Independent PCM definition, not rendered through the analyzed model.
    private func control(_ wave: Waveform, phase: Double, attack: Int, release: Int) throws -> PCMBuffer {
        var samples = [Int16]()
        let frames = 6_257, rate = 16_000
        for frame in 0..<frames {
            let t = Double(frame) * 183.625 / Double(rate) + phase / (2 * .pi)
            let phase = t - floor(t)
            let level: Double = switch wave {
            case .sine: sin(phase * 2 * .pi)
            case .triangle: 1 - 4 * abs(phase - 0.5)
            case .square: phase < 0.5 ? 1 : -1
            }
            var edge = 1.0
            if attack > 0 { edge = min(edge, Double(frame) / Double(attack)) }
            if release > 0 { edge = min(edge, Double(frames - frame - 1) / Double(release)) }
            samples.append(Int16((level * 17_589 * edge).rounded()))
        }
        return try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
    }

    @Test func independentLevelPhaseAndAsymmetricRamps() throws {
        for wave in Waveform.allCases {
            for phase in [-0.931, 0.33, .pi / 2, .pi * 2 * 0.13] {
                let signal = try control(wave, phase: phase, attack: 125, release: 312)
                let model = try recovered(signal)
                #expect(model.partials.first?.wave == wave)
            }
        }
        let a = try control(.triangle, phase: -0.931, attack: 0, release: 0)
        let b = try control(.square, phase: 0.33, attack: 71, release: 189)
        let stereo = try PCMBuffer(sampleRate: a.sampleRate, channels: 2,
                                   samples: zip(a.samples, b.samples).flatMap { [$0, $1] })
        let model = try recovered(stereo)
        #expect(model.partials.map(\.wave) == [.triangle, .square])
    }

    @Test func alteredSamplesAndDCNeverPassAsExactWaves() throws {
        let signal = try control(.sine, phase: 0.33, attack: 71, release: 189)
        var changed = signal.samples
        changed[changed.count - 2] += 2
        for values in [changed, Array(repeating: Int16(23), count: 5_000), Array(repeating: 0, count: 500)] {
            let buffer = try PCMBuffer(sampleRate: signal.sampleRate, channels: 1, samples: values)
            #expect(try SpectralSound.simpleWave(buffer) == nil)
        }
    }

    @Test func cancellationIsPropagated() async throws {
        let input = try control(.square, phase: 0, attack: 0, release: 0)
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try SpectralSound.simpleWave(input)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
