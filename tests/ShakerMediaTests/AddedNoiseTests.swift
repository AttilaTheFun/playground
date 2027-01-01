import Foundation
import ShakerMedia
import Testing

@Test func aLoudNoteCannotHideAQuietNoiseBurstOnOneChannel() throws {
    let rate = 16_000
    var a = [Int16](), b = [Int16]()
    var state: UInt32 = 991
    for i in 0..<(2 * rate) {
        let t = Double(i) / Double(rate)
        let tone = Int16((t < 1 ? 16_000 : 64) * sin(2 * Double.pi * 400 * t))
        state = state &* 1_664_525 &+ 1_013_904_223
        let noise = (1.2..<1.7).contains(t) ? Int16(truncatingIfNeeded: state >> 16) / 95 : 0
        a += [tone, tone]
        b += [tone, tone + noise]
    }
    let input = try PCMBuffer(sampleRate: rate, channels: 2, samples: a)
    let output = try PCMBuffer(sampleRate: rate, channels: 2, samples: b)
    let result = try ReconstructionScore(original: input, reproduction: output)
    #expect(result.score > 0.999)
    #expect(result.match == result.addedNoise.score)
    #expect(result.match < 0.99)
    #expect((1.15...1.45).contains(result.addedNoise.start))
    #expect(result.addedNoise.duration == 0.3)
    let reversed = try ReconstructionScore(original: output, reproduction: input)
    #expect(reversed.addedNoise.score > 0.9999)
    let same = try ReconstructionScore(original: output, reproduction: output)
    #expect(same.match == 1 && same.addedNoise.duration == 0)
}

@Test func theNoiseCheckCannotForgiveMissingOrInvertedTones() throws {
    let a = try PCMBuffer(sampleRate: 8_000, channels: 1, samples: [2, -38, 74, 6])
    for b in [a.samples.map { -$0 }, [0, 0, 0, 0]] {
        let result = try ReconstructionScore(
            original: a, reproduction: PCMBuffer(sampleRate: a.sampleRate, channels: 1, samples: b))
        #expect(result.addedNoise.score == 1)
        #expect(result.match == 0)
    }
}

@Test func oneFrameAndNonstandardRatesYieldABoundedDiagnostic() throws {
    for rate in [8_001, 11_025, 22_050, 32_001, 44_100, 88_200, 96_000] {
        let a = try PCMBuffer(sampleRate: rate, channels: 1, samples: [0])
        let b = try PCMBuffer(sampleRate: rate, channels: 1, samples: [1])
        let score = try ReconstructionScore(original: a, reproduction: b)
        #expect(score.match == 0)
        #expect((0...1).contains(score.addedNoise.score))
        #expect(score.addedNoise.start + score.addedNoise.duration <= a.duration)
    }
}
