#if canImport(ShakerMedia)
import Foundation
import ShakerMedia

/// A dry comparison. This value lives only in the editor until the person
/// chooses to replace the input. No file is created by analyzing a WAV.
struct AudioReconstruction: Sendable {
    let original: PCMBuffer
    let sound: SpectralSound
    let reproduction: PCMBuffer
    let comparison: SpectralComparison
    let sourceBytes: Int

    static func analyze(_ original: PCMBuffer, detail: SpectralSound.Detail,
                        progress: (Double) -> Void = { _ in }) throws -> Self {
        let sound = try SpectralSound.reconstructing(original, detail: detail, progress: progress)
        return try compare(original, sound: sound)
    }

    static func compare(_ original: PCMBuffer, sound: SpectralSound) throws -> Self {
        try Task.checkCancellation()
        let reproduction = try sound.render()
        try Task.checkCancellation()
        let comparison = try SpectralComparison(original: original, reproduction: reproduction)
        let bytes = try MediaDocument.audio(AudioRecipe(source: .synthesized(sound))).swiftSource().utf8.count
        return Self(original: original, sound: sound, reproduction: reproduction, comparison: comparison,
                    sourceBytes: bytes)
    }
}
#endif
