import Foundation

public enum MediaFailure: LocalizedError, Equatable {
    case invalidSource, invalidEffect, frozen, invalidImage, invalidAudio, limit
    case invalidResource, missingResource, embeddingLimit
    case invalidSpectrum, silentAudio, shortAudio, invalidSoundName

    public var errorDescription: String? {
        switch self {
        case .invalidSource: "Use a single ShakerMedia recipe with literal parameters."
        case .invalidEffect: "Check the effect’s parameters and position."
        case .frozen: "Unfreeze this recipe before editing."
        case .invalidSpectrum: "Check the oscillator, noise band and envelope values. Times must increase within the sound."
        case .silentAudio: "There’s no audible signal to analyze. Choose another sound."
        case .shortAudio: "Choose a sound with at least 16 sample frames."
        case .invalidSoundName: "Start the name with A–Z. Use up to 64 letters (A–Z, a–z) and numbers."
        case .invalidImage: "Choose an uncompressed 24-bit BMP or a valid RGB image."
        case .invalidAudio: "Choose a mono or stereo WAV at 8–96 kHz with 8-, 16-, 24- or 32-bit PCM or 32- or 64-bit float samples."
        case .invalidResource: "Use a relative BMP or WAV path in the package’s Resources directory."
        case .missingResource: "Open the complete package with its original media resource."
        case .embeddingLimit: "Only BMP or WAV data up to 64 KiB can be embedded in Swift. For larger files, open a writable package with a Resources folder in Shaker."
        case .limit: "This asset exceeds the editor’s size or effect limit."
        }
    }
}

enum MediaBytes {
    static let resourceLimit = 4 * 1024 * 1024
}

extension Array where Element == UInt8 {
    func u16(_ at: Int) -> Int { Int(self[at]) | (Int(self[at + 1]) << 8) }
    func u32(_ at: Int) -> Int { u16(at) | (u16(at + 2) << 16) }
    mutating func put16(_ n: Int) {
        append(UInt8(truncatingIfNeeded: n))
        append(UInt8(truncatingIfNeeded: n >> 8))
    }
    mutating func put32(_ n: Int) {
        put16(n)
        put16(n >> 16)
    }
}
