import Foundation
import ShakerMedia
import Testing

/// Four loud harmonics in the center mask a much quieter upper partial,
/// entirely in the side channel. A mono mix or a whole-clip energy check
/// alone would pass even if the upper voice disappeared completely.
@Test(arguments: [SpectralSound.Detail.compact, .detailed])
func faintStereoHarmonicSurvivesTheEditableBudget(detail: SpectralSound.Detail) throws {
    let rate = 31_997
    var samples = [Int16]()
    for i in 0..<Int(Double(rate) * 0.35) {
        let t = Double(i) / Double(rate)
        let x = 2 * Double.pi * 340 * t
        let mid = 0.32 * sin(x) + 0.18 * sin(2 * x) + 0.11 * sin(3 * x) + 0.07 * sin(4 * x)
        let side = 0.003 * sin(12 * x + 0.45)
        let window = min(1, max(0, (t - 0.025) * 50), max(0, (0.30 - t) * 12))
        for value in [mid + side, mid - side] {
            samples.append(Int16((32_768 * window * value).rounded()))
        }
    }
    let input = try PCMBuffer(sampleRate: rate, channels: 2, samples: samples)
    let patch = try SpectralSound(analyzing: input, detail: detail)
    let document = MediaDocument.audio(AudioRecipe(source: .synthesized(patch)))
    let source = try document.swiftSource()
    #expect(source.utf8.count <= (detail == .compact ? samples.count / 5 : 131_072))
    let decoded = try MediaDocument(swiftSource: source)
    #expect(decoded == document)
    guard case .audio(let recipe) = decoded else { throw MediaFailure.invalidSource }
    let output = try recipe.render()
    #expect(output.samples.prefix(rate / 25).allSatisfy { $0 == 0 })
    #expect(output.samples.suffix(rate / 12).allSatisfy { $0 == 0 })
    #expect(try ReconstructionScore(original: input, reproduction: output).match > 0.999)
    var energy = 0.0, error = 0.0
    for i in stride(from: 0, to: samples.count, by: 2) {
        let target = Double(samples[i]) - Double(samples[i + 1])
        let residual = Double(output.samples[i]) - Double(output.samples[i + 1]) - target
        energy += target * target
        error += residual * residual
    }
    #expect(error < energy * 0.1)
}
