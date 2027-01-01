import Foundation
import ShakerMedia
import Testing

private func windSample(rate: Int, stereo: Bool) throws -> PCMBuffer {
    var samples = [Int16]()
    for i in 0..<(rate / 4) {
        let t = Double(i) / Double(rate)
        // A short plateau with a changing level, then a distinctly quiet tail.
        let amplitude = max(0, min(1, t / 0.047, (0.165 - t) / 0.04))
        let phase = 2 * Double.pi * (330.2 * t + 5.0 * t * t)
        let wave = sin(phase) + 0.28 * sin(2 * phase + 0.3)
        let sample = Int16((wave * amplitude * 12_000).rounded())
        samples.append(sample)
        if stereo { samples.append(-sample) } // Mono cancellation cannot hide this note.
    }
    return try PCMBuffer(sampleRate: rate, channels: stereo ? 2 : 1, samples: samples)
}

@Test(arguments: [8_000, 44_100, 96_000])
func sustainLoopKeepsAttackAndMeetsAtTheOriginalStereoBoundary(rate: Int) throws {
    let source = try windSample(rate: rate, stereo: true)
    let loop = try SustainLoop(buffer: source, hertz: 331)
    let first = Int((loop.start * Double(rate)).rounded())
    let end = Int((loop.end * Double(rate)).rounded())
    #expect(loop.buffer.channels == 2)
    #expect(loop.buffer.sampleRate == rate)
    #expect(loop.buffer.frameCount == source.frameCount)
    #expect(first >= rate * 4 / 100)
    #expect((rate * 35 / 1000...rate * 130 / 1000).contains(end - first))
    #expect(end < rate * 16 / 100)
    let samples = loop.buffer.samples
    #expect(samples.prefix(2 * first).elementsEqual(source.samples.prefix(2 * first)))
    #expect(samples.dropFirst(2 * end).elementsEqual(source.samples.dropFirst(2 * end)))
    for channel in 0..<2 {
        #expect(samples[2 * (end - 1) + channel] == source.samples[2 * (first - 1) + channel])
    }
    #expect((first..<end).allSatisfy { samples[2 * $0] == -samples[2 * $0 + 1] })
    // Check energy through the entire crossfade and across the wrap.
    let window = rate / 100
    let energies = stride(from: first, to: end, by: window / 8).map { frame in
        var energy = 0.0
        for j in 0..<window {
            let sample = Double(samples[2 * (first + (frame - first + j) % (end - first))])
            energy += sample * sample
        }
        return energy
    }
    let low = try #require(energies.min())
    let high = try #require(energies.max())
    #expect(low > high * 0.7)
}

@Test func sustainLoopResolvesMonoAtAnIntegralNumberOfCycles() throws {
    let rate = 44_100
    let source = try windSample(rate: rate, stereo: false)
    let loop = try SustainLoop(buffer: source, hertz: 331)
    let cycles = (loop.end - loop.start) * 331
    #expect(abs(cycles - cycles.rounded()) < 0.05)
    #expect(loop.buffer.channels == 1)
    #expect(loop.buffer.samples != source.samples)
}

@Test func sustainLoopRejectsInvalidPitchesShortClipsSilenceAndImpulses() throws {
    let source = try windSample(rate: 8_000, stereo: false)
    for hz in [0, -440, 4_000, Double.nan, .infinity] {
        #expect(throws: MediaFailure.invalidAudio) { try SustainLoop(buffer: source, hertz: hz) }
    }
    let short = try PCMBuffer(sampleRate: 8_000, channels: 1, samples: [0, 1, 2, 3])
    #expect(throws: MediaFailure.shortAudio) { try SustainLoop(buffer: short, hertz: 330) }
    var samples = [Int16](repeating: 0, count: 1_600)
    let silence = try PCMBuffer(sampleRate: 8_000, channels: 1, samples: samples)
    #expect(throws: MediaFailure.silentAudio) { try SustainLoop(buffer: silence, hertz: 330) }
    samples[750] = .max
    let impulse = try PCMBuffer(sampleRate: 8_000, channels: 1, samples: samples)
    #expect(throws: MediaFailure.invalidSpectrum) { try SustainLoop(buffer: impulse, hertz: 330) }
}
