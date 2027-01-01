import Foundation
import ShakerMedia
import Testing

/// A short cluster of ringing partials over a much slower decay. Two
/// different arrival times keep the fit independent of analysis hop edges.
@Test(arguments: [16_000, 44_100])
func separateStrikesPreservePhaseThroughTheFirstTenMilliseconds(rate: Int) throws {
    let times = [0.02476, 0.6123]
    var samples = [Int16]()
    for i in 0..<rate {
        let t = Double(i) / Double(rate)
        var sample = 0.0
        for onset in times where t >= onset {
            let a = t - onset
            let decay = 0.07 * exp(-16 * a) * sin(2 * Double.pi * 1572.23 * a)
            let first = min(1, a / 0.00027) * max(0, 1 - (a - 0.00027) / 0.00360)
            let second = min(1, a / 0.00043) * max(0, 1 - (a - 0.00043) / 0.00522)
            let high = 0.19 * first * sin(2 * Double.pi * 6431.27 * a + 0.2)
            let mid = 0.20 * second * sin(2 * Double.pi * 3273.71 * a - 0.34)
            let bright = 0.10 * second * sin(2 * Double.pi * 4472.13 * a + 1.2)
            sample += decay + high + mid + bright
        }
        samples.append(Int16((sample * 32_768).rounded()))
    }
    let input = try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
    for detail in [SpectralSound.Detail.compact, .detailed] {
        let model = try SpectralSound(analyzing: input, detail: detail)
        let source = try MediaDocument.audio(AudioRecipe(source: .synthesized(model))).swiftSource()
        #expect(model.partials.count <= detail.voices + 12)
        #expect(source.utf8.count <= (detail == .compact ? max(4096, rate / 5) : 131_072))
        guard case .audio(let patch) = try MediaDocument(swiftSource: source) else { throw MediaFailure.invalidSource }
        let output = try patch.render()
        #expect(try ReconstructionScore(original: input, reproduction: output).score > 0.99)
        for onset in times {
            var energy = 0.0, error = 0.0
            let start = Int(onset * Double(rate))
            for i in start..<(start + rate / 100) {
                let x = Double(samples[i]), d = x - Double(output.samples[i])
                energy += x * x
                error += d * d
            }
            #expect(error < energy * 0.01)
        }
    }
}
