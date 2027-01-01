import Foundation
import ShakerMedia
import Testing

struct SpectralBoundaryTests {
    private func check(_ samples: [Int16], channels: Int = 1) throws -> SpectralSound.Partial {
        let buffer = try PCMBuffer(sampleRate: 48_000, channels: channels, samples: samples)
        let restored = try PCMBuffer(wav: buffer.wav())
        let fitted = try #require(try SpectralSound.simpleWave(restored))
        #expect(fitted.partials.count == 1 && fitted.noise.isEmpty)
        let document = MediaDocument.audio(AudioRecipe(source: .synthesized(fitted)))
        guard case .audio(let audio) = try MediaDocument(swiftSource: document.swiftSource()) else {
            throw MediaFailure.invalidSource
        }
        #expect(try audio.render() == buffer)
        return try #require(fitted.partials.first)
    }

    @Test func fullScaleSignedSquareKeepsBothEndpoints() throws {
        var samples = [Int16]()
        for i in 0...7_600 {
            let ramp = min(1, Double(i) / 123, Double(7_600 - i) / 249)
            let cycle = Double(i) * 921.58 / 48_000 + 0.041
            let value = cycle - floor(cycle) < 0.5 ? 32_768.0 : -32_768.0
            samples.append(Int16(clamping: Int((value * ramp).rounded())))
        }
        #expect(samples.contains(.min) && samples.contains(.max))
        let voice = try check(samples)
        #expect(voice.wave == .square && voice.gain == 1)
        samples[3_000] /= 2
        let damaged = try PCMBuffer(sampleRate: 48_000, channels: 1, samples: samples)
        #expect(try SpectralSound.simpleWave(damaged) == nil)
    }

    @Test func initialPhaseAcrossTheWrapAndSilenceInEitherChannel() throws {
        for phase in [-4.18, 3.74] {
            var sound = [Int16](repeating: 0, count: 812)
            for i in 0...8_791 {
                let ramp = min(1, Double(i) / 181, Double(8_791 - i) / 403)
                let x = 2 * Double.pi * 209.513 * Double(i) / 48_000 + phase
                sound.append(Int16((sin(x) * 15_614 * ramp).rounded()))
            }
            sound += [Int16](repeating: 0, count: 631)
            let side = phase < 0 ? 0 : 1
            let voice = try check(sound.flatMap { side == 0 ? [$0, 0] : [0, $0] }, channels: 2)
            #expect(voice.channel == side && voice.wave == .sine)
            #expect(voice.envelope.count == 4)
            #expect(voice.envelope.first?.time == 812.0 / 48_000)
        }
    }
}
