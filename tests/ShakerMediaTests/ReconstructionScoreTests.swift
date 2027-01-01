import Foundation
import ShakerMedia
import Testing

struct ReconstructionScoreTests {
    func signal(_ samples: [Int16], channels: Int = 1, rate: Int = 44_100) throws -> PCMBuffer {
        try PCMBuffer(sampleRate: rate, channels: channels, samples: samples)
    }

    @Test func scoreMeasuresEqualLengthWAVsWithoutGainOrAlignment() throws {
        let a = try signal([3, 0, 1, 0])
        let b = try signal([3, 0, 0, 0])
        let result = try ReconstructionScore(originalWAV: a.wav(), reproductionWAV: b.wav())
        #expect(result.score == 0.9)
        #expect(!result.exact)
        #expect(result.originalEnergy == 10 && result.errorEnergy == 1)
        #expect(result.differentSamples == 1 && result.peakAbsoluteError == 1)
        #expect(abs(try #require(result.decibels) - 10) < 1e-10)
        let shifted = try signal([0, 3, 0, 1])
        #expect(try ReconstructionScore(original: a, reproduction: shifted).score == 0)
        let quieter = try ReconstructionScore(original: signal([2, -4]), reproduction: signal([1, -2]))
        #expect(quieter.score == 0.75)
    }

    @Test func silenceAndIdentityHaveExplicitEndpoints() throws {
        let a = try signal([Int16.min, Int16.max])
        let silent = try signal([0, 0])
        for value in [a, silent] {
            let perfect = try ReconstructionScore(originalWAV: value.wav(), reproductionWAV: value.wav())
            #expect(perfect.score == 1 && perfect.exact && perfect.decibels == nil)
        }
        #expect(try ReconstructionScore(original: a, reproduction: silent).score == 0)
        #expect(try ReconstructionScore(original: silent, reproduction: a).score == 0)
        let swapped = try ReconstructionScore(original: a, reproduction: signal([.max, .min]))
        #expect(swapped.score == 0 && swapped.peakAbsoluteError == 65_535)
        #expect(swapped.errorEnergy == 8_589_672_450)
    }

    @Test func everyChannelAndSampleCountsEvenAtTheLimit() throws {
        var values = [Int16](repeating: .min, count: 1_200_000)
        let a = try signal(values, channels: 2)
        values[values.count - 1] += 1
        let b = try signal(values, channels: 2)
        let small = try ReconstructionScore(original: a, reproduction: b)
        #expect(!small.exact && small.differentSamples == 1 && small.score < 1)
        let c = try signal([Int16](repeating: .max, count: values.count), channels: 2)
        let large = try ReconstructionScore(original: a, reproduction: c)
        #expect(large.errorEnergy == 5_153_803_470_000_000)
        #expect(large.differentSamples == values.count && large.score == 0)
    }

    @Test func incompatibleInputsAreRefusedWithoutCroppingOrResampling() throws {
        let source = try signal([2, -2, 2, -2], channels: 2)
        for other in try [signal([2, -2], channels: 2), signal([2, -2, 2, -2]),
                          signal([2, -2, 2, -2], channels: 2, rate: 48_000)] {
            #expect(throws: MediaFailure.invalidAudio) {
                try ReconstructionScore(original: source, reproduction: other)
            }
        }
        #expect(throws: MediaFailure.invalidAudio) {
            try ReconstructionScore(originalWAV: Data(), reproductionWAV: source.wav())
        }
    }
}
