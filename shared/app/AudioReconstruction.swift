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

    static func analyze(_ original: PCMBuffer, detail: SpectralSound.Detail) throws -> Self {
        let sound = try SpectralSound(analyzing: original, detail: detail)
        let reproduction = try sound.render()
        let comparison = try SpectralComparison(original: original, reproduction: reproduction)
        return Self(original: original, sound: sound, reproduction: reproduction, comparison: comparison)
    }
}
#endif
