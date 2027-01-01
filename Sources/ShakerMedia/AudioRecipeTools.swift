import Foundation
import Synchronization

public extension AudioInput {
    var isSnapshot: Bool {
        if case .synthesized = self { return true }
        return embedded
    }

    func keepsModel(after effects: [AudioEffect]) -> Bool {
        if case .reconstruct = effects.last { return true }
        if case .synthesized = self { return effects.isEmpty }
        return false
    }

    func materializing(_ effects: [AudioEffect]) throws -> Self {
        try Self.checkEffects(effects)
        if case .reconstruct(let detail) = effects.last {
            let original = try render(Array(effects.dropLast()))
            return .synthesized(try SpectralSound.reconstructing(original, detail: detail))
        }
        if effects.isEmpty, case .synthesized(let sound) = self {
            try sound.validate()
            return self
        }
        return .storing(try render(effects))
    }

    internal static func checkEffects(_ effects: [AudioEffect]) throws {
        guard effects.count <= 24 else { throw MediaFailure.limit }
        // Bound the work of an imported literal independently of the number
        // of cheap volume, fade or trim operations.
        var analyses = 0
        for case .reconstruct in effects {
            analyses += 1
            guard analyses <= 2 else { throw MediaFailure.limit }
        }
    }
}

public extension MediaRecipe where Input == AudioInput {
    /// Insert a live step, or change the settings of the step at this position.
    func reconstructing(_ detail: SpectralSound.Detail, at index: Int) throws -> Self {
        guard (0...effects.count).contains(index) else { throw MediaFailure.invalidEffect }
        var pipeline = effects
        if index < pipeline.count, case .reconstruct = pipeline[index] {
            pipeline[index] = .reconstruct(detail)
        } else {
            pipeline.insert(.reconstruct(detail), at: index)
        }
        return try replacing(effects: pipeline)
    }

    /// Flatten just the selected prefix to Swift. Leave the following effects
    /// editable and avoid applying earlier effects a second time.
    func replacingReconstruction(with sound: SpectralSound, at index: Int) throws -> Self {
        guard !isFrozen else { throw MediaFailure.frozen }
        guard (0...effects.count).contains(index) else { throw MediaFailure.invalidEffect }
        var start = index
        if index < effects.count, case .reconstruct = effects[index] { start += 1 }
        let result = Self(source: .synthesized(sound), effects: Array(effects.dropFirst(start)))
        try result.validate()
        return result
    }
}

/// The three current quality levels fit in a small, process-local cache.
/// Compare all PCM samples, channels and rate. Editing a file in place or
/// swapping instruments cannot return a result for an earlier recording.
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
private enum AnalysisCache {
    struct Entry: Sendable {
        let input: PCMBuffer
        let detail: SpectralSound.Detail
        let sound: SpectralSound
    }
    static let recent = Mutex<[Entry]>([])
}

public extension SpectralSound {
    /// Same analysis as init(analyzing:detail:), with bounded reuse between
    /// audition, editing and freezing. Nothing is written to the project.
    static func reconstructing(_ input: PCMBuffer, detail: Detail = .balanced) throws -> Self {
        try reconstructing(input, detail: detail, progress: { _ in })
    }

    static func reconstructing(_ input: PCMBuffer, detail: Detail, progress: (Double) -> Void) throws -> Self {
        try Task.checkCancellation()
        guard #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) else {
            return try Self(analyzing: input, detail: detail, progress: progress)
        }
        if let result = AnalysisCache.recent.withLock({ entries in
            entries.last { $0.detail == detail && $0.input == input }?.sound
        }) {
            progress(1)
            return result
        }
        let sound = try Self(analyzing: input, detail: detail, progress: progress)
        try rememberAnalysis(sound, for: input, detail: detail)
        return sound
    }

    /// Accept only the result of our own analysis worker. Imported models
    /// and third-party tool output must never populate the analysis cache.
    @_spi(ShakerAnalysis)
    static func rememberAnalysis(_ sound: Self, for input: PCMBuffer, detail: Detail) throws {
        try Task.checkCancellation()
        guard sound.sampleRate == input.sampleRate, sound.channels == input.channels,
              sound.frames == input.frameCount, sound.frames >= 16 else { throw MediaFailure.invalidSpectrum }
        try sound.validate()
        guard #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) else { return }
        AnalysisCache.recent.withLock { entries in
            entries.removeAll { $0.detail == detail && $0.input == input }
            if entries.count == 3 { entries.removeFirst() }
            entries.append(.init(input: input, detail: detail, sound: sound))
        }
    }

    static func clearReconstructionCache() {
        if #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) {
            AnalysisCache.recent.withLock { $0.removeAll() }
        }
    }
}
