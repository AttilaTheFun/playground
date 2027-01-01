import Foundation
import ShakerMedia
import Testing

// Evaluate the continuous signals directly. No SpectralSound or renderer
// parameters are available to the analyzer beyond the resulting samples.
private func transient(rate: Int, value: (Double) -> Double) throws -> PCMBuffer {
    let samples = (0...(rate * 83 / 100)).map { frame in
        Int16((32_768 * value(Double(frame) / Double(rate))).rounded())
    }
    return try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
}

@Test func aDescendingChirpRecoversItsStartRateAndSlope() throws {
    let input = try transient(rate: 44_100) { t in
        0.37 * sin(2 * .pi * (612.37 - 209.125 * t) * t - 1.42)
    }
    let sound = try SpectralSound(analyzing: input)
    let tone = try #require(sound.partials.first)
    #expect(sound.partials.count == 1 && sound.noise.isEmpty && tone.envelope.isEmpty)
    #expect(tone.frequency == 612.37 && tone.phase == -1.42 && tone.gain == 0.37)
    try #require(tone.pitch.count == 2)
    #expect(tone.pitch[0] == .init(0, 1))
    #expect(abs(tone.pitch[1].value * tone.frequency - (612.37 - 418.25 * 0.83)) < 1e-8)
    #expect(try sound.render().samples.elementsEqual(input.samples))

    // One changed PCM bin must disqualify the clean reconstruction.
    var changed = input.samples
    changed[321] += 1
    let other = try PCMBuffer(sampleRate: input.sampleRate, channels: 1, samples: changed)
    let fallback = try SpectralSound(analyzing: other)
    #expect(fallback != sound)
}

@Test(arguments: [16_000, 32_000])
func aPhasedSineRecoversItsFourEnvelopeSegments(rate: Int) throws {
    let input = try transient(rate: rate) { t in
        let amplitude: Double
        if t < 0.046 { amplitude = t / 0.046 }
        else if t < 0.272 { amplitude = 1 - 0.54 * (t - 0.046) / (0.272 - 0.046) }
        else if t < 0.696 { amplitude = 0.46 }
        else { amplitude = 0.46 * (0.83 - t) / (0.83 - 0.696) }
        return 0.37 * amplitude * sin(2 * .pi * 312.46 * t - 0.57)
    }
    let sound = try SpectralSound(analyzing: input, detail: .compact)
    let tone = try #require(sound.partials.first)
    #expect(sound.partials.count == 1 && sound.noise.isEmpty && tone.pitch.isEmpty)
    #expect(tone.frequency == 312.46 && tone.phase == -0.57 && tone.gain == 0.37)
    #expect(tone.envelope == [
        .init(0, 0), .init(0.046, 1), .init(0.272, 0.46), .init(0.696, 0.46), .init(0.83, 0),
    ])
    #expect(try sound.render().samples.elementsEqual(input.samples))
}
