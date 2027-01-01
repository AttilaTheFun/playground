import Foundation
import ShakerMedia
import Testing

private func power(_ samples: ArraySlice<Int16>) -> Double {
    samples.reduce(0.0) { $0 + Double($1) * Double($1) }
}

@Test func aConstantRecordingOffsetCannotTurnIntoNoise() throws {
    let flat = try PCMBuffer(sampleRate: 16_000, channels: 1, samples: [Int16](repeating: -12_345, count: 32))
    #expect(throws: MediaFailure.silentAudio) { try SpectralSound(analyzing: flat) }

    let rate = 16_000
    var samples = [Int16]()
    for i in 0..<rate {
        let t = Double(i) / Double(rate)
        samples.append(Int16(13_500 + 6_800 * sin(2 * .pi * 407.25 * t)))
        samples.append(-2_700)
    }
    let input = try PCMBuffer(sampleRate: rate, channels: 2, samples: samples)
    let sound = try SpectralSound(analyzing: input)
    let output = try sound.render()
    #expect(sound.partials.count == 1 && sound.noise.isEmpty)
    #expect(stride(from: 1, to: samples.count, by: 2).allSatisfy { output.samples[$0] == 0 })
    let comparison = try SpectralComparison(original: input, reproduction: output)
    #expect(comparison.bandDifference < 0.01)
    #expect(comparison.relativeError > 0.8) // Raw waveform error includes the original offset.
}

@Test func shortBurstsDoNotSmearIntoTheGapsBetweenThem() throws {
    let rate = 44_100, step = rate / 4
    var state = UInt32(431)
    let samples = (0..<(2 * rate)).map { i -> Int16 in
        guard i % step < 80 else { return 0 }
        state = state &* 1_664_525 &+ 1_013_904_223
        return Int16(truncatingIfNeeded: state >> 16) / 2
    }
    let input = try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
    let sound = try SpectralSound(analyzing: input)
    let output = try sound.render()
    for first in stride(from: 0, to: samples.count, by: step) {
        let active = first..<(first + 80)
        let gap = (first + 81)..<(first + step - 1)
        #expect(power(output.samples[active]) > 0.5 * power(samples[active]))
        #expect(power(output.samples[gap]) < 0.001 * power(samples[active]))
    }
}

@Test func aLongSteadyNoiseDoesNotAcquireLargeVolumeSwings() throws {
    let rate = 16_000
    var state = UInt32(771)
    let samples = (0..<(rate * 12)).map { _ -> Int16 in
        state = state &* 1_664_525 &+ 1_013_904_223
        return Int16(truncatingIfNeeded: state >> 16) / 3
    }
    let input = try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
    let output = try SpectralSound(analyzing: input).render()
    let step = rate / 10
    var error = 0.0
    for start in stride(from: 0, to: samples.count, by: step) {
        let chunk = start..<(start + step)
        let ratio = sqrt(power(output.samples[chunk]) / power(samples[chunk]))
        error += (1 - ratio) * (1 - ratio)
    }
    let deviation = sqrt(error / Double(samples.count / step))
    #expect(deviation < 0.05)
}
