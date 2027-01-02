import Foundation
import ShakerMedia
import Testing

/// A small burst of air accompanies a much louder gliding tone. Duplicate
/// the channel to expose any stereo image added by independent noise seeds.
@Test(arguments: [16_000, 24_000])
func quietBreathSurvivesAPitchedAttack(rate: Int) throws {
    var seed: UInt32 = 42
    var previous = 0.0
    var samples = [Int16]()
    for i in 0..<(rate / 2) {
        let t = Double(i) / Double(rate) - 0.018
        seed = seed &* 1_664_525 &+ 1_013_904_223
        let x = Double(seed) / 2_147_483_648 - 1
        let air = 0.0028 * max(0, 1 - abs(t - 0.036) / 0.036) * (x - previous)
        previous = x
        let level = max(0, min(1, (t - 0.012) / 0.026, (0.36 - t) / 0.054))
        let tone = 0.16 * level * sin(2 * .pi * t * (653 + 31 * t))
        let mono = Int16(((tone + air) * 32_768).rounded())
        samples += [mono, mono]
    }
    let input = try PCMBuffer(sampleRate: rate, channels: 2, samples: samples)
    let early = 0..<rate / 5
    let late = rate / 3..<rate / 2
    func energy(_ signal: [Int16], in range: Range<Int>) -> Double {
        range.reduce(0.0) { $0 + Double(signal[2 * $1]) * Double(signal[2 * $1]) }
    }
    for detail in [SpectralSound.Detail.compact, .detailed] {
        let fit = try SpectralSound(analyzing: input, detail: detail)
        let source = try MediaDocument.audio(AudioRecipe(source: .synthesized(fit))).swiftSource()
        #expect(source.utf8.count <= (detail == .compact ? max(4_096, samples.count / 5) : 131_072))
        let output = try fit.render()
        #expect(try ReconstructionScore(original: input, reproduction: output).match > 0.999)
        #expect(fit.noiseCorrelation == 1)
        #expect(fit.noise.allSatisfy { $0.low >= 1_000 })
        var texture = fit
        texture.partials.removeAll()
        let breath = try texture.render().samples
        let attack = energy(breath, in: early)
        #expect(attack > 0.00001 * energy(samples, in: early))
        #expect(attack < 0.001 * energy(samples, in: early))
        #expect(energy(breath, in: late) == 0)
        #expect(early.allSatisfy { breath[2 * $0] == breath[2 * $0 + 1] })
    }
}

/// A fixed 500 Hz tone with a quiet triangular burst of broadband air.
/// In both trials the 1.4–2.9 kHz band falls from its peak to silence
/// in eight hops. The penultimate measurement has reached zero. Its
/// linear estimate of 1/8 is exactly on the simplification threshold.
@Test(arguments: [48, 56])
func breathAtOneEighthErrorDoesNotAddAKnot(amplitude: Int) throws {
    let tone = [0, 1913, 3536, 4619, 5000, 4619, 3536, 1913,
                0, -1913, -3536, -4619, -5000, -4619, -3536, -1913]
    var seed: UInt32 = 42
    var samples = [Int16]()
    for i in 0..<1_600 {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        let level = max(0, 936 - 2 * abs(i - 512))
        let air = (Int(seed >> 16) - 32_768) * level * amplitude / (32_768 * 936)
        samples.append(Int16(tone[i % tone.count] + air))
    }
    let input = try PCMBuffer(sampleRate: 8_000, channels: 1, samples: samples)
    let fit = try SpectralSound(analyzing: input, detail: .balanced)
    let breath = try #require(fit.noise.first { $0.low == 1_400 })
    let release = Array(breath.envelope.suffix(2))
    #expect(release == [.init(0.064, 1), .init(0.128, 0)])
}
