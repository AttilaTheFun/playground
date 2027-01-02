import Foundation
@_spi(ShakerAnalysis) import ShakerMedia

extension BrowserProjectHost {
    private struct WorkerFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// A detached Swift task can still occupy the browser's only UI thread.
    /// Use a Web Worker and terminate just this invocation on cancellation.
    private static func performMedia(_ job: AudioJob, progress: (@Sendable (Double) -> Void)? = nil)
        async throws -> AudioJob.Reply {
        let id = UUID().uuidString
        let unavailable = WorkerFailure(message: "Couldn’t run the media processor. Try a smaller sample or reload the app.")
        guard let service else { throw unavailable }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let input = try String(decoding: encoder.encode(job), as: UTF8.self)
        let reply: AudioJob.Reply
        let observer = Task { @MainActor in
            guard let progress else { return }
            var previous = 0.0
            while !Task.isCancelled, previous < 1 {
                guard let next = try? await service.nextAudioProgress(id: id, after: previous),
                      !Task.isCancelled, next > previous, next <= 1 else { return }
                previous = next
                progress(next)
            }
        }
        defer { observer.cancel() }
        do {
            let text = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await service.processAudio(id: id, input: input, preview: job.preview)
            } onCancel: {
                Task { @MainActor in BrowserProjectHost.service?.cancelAudio(id: id) }
            }
            try Task.checkCancellation()
            reply = try JSONDecoder().decode(AudioJob.Reply.self, from: Data(text.utf8))
        } catch {
            try Task.checkCancellation()
            throw unavailable
        }
        if case .failed(let message) = reply { throw WorkerFailure(message: message) }
        return reply
    }

    static func traceImage(_ input: RGBImage, settings: TraceSettings) async throws -> VectorImage {
        let result = try await performMedia(.trace(bmp: input.bmp(), settings: settings))
        guard case .traced(let drawing) = result, drawing.width == input.width, drawing.height == input.height
        else { throw MediaFailure.invalidImage }
        try drawing.validate()
        return drawing
    }

    static func renderImage(_ input: ImageRecipe) async throws -> (image: RGBImage, drawing: VectorImage?) {
        let source = try MediaDocument.image(input.selfContained()).swiftSource()
        let result = try await performMedia(.renderImage(source: source))
        guard case .image(let bytes, let drawing) = result else { throw MediaFailure.invalidSource }
        let image = try RGBImage(bmp: bytes)
        if let drawing {
            guard drawing.width == image.width, drawing.height == image.height else { throw MediaFailure.invalidImage }
            try drawing.validate()
        }
        return (image, drawing)
    }

    static func analyzeAudio(_ input: PCMBuffer, detail: SpectralSound.Detail,
                             progress: (@Sendable (Double) -> Void)? = nil) async throws -> AudioReconstruction {
        let reply = try await performMedia(.analyze(wav: input.wav(), detail: detail.rawValue), progress: progress)
        guard case .analyzed(let source, let result, let comparison) = reply,
              case .audio(let recipe) = try MediaDocument(swiftSource: source),
              case .synthesized(let sound) = recipe.source, recipe.effects.isEmpty, !recipe.isFrozen
        else { throw MediaFailure.invalidSource }
        let reproduction = try PCMBuffer(wav: result)
        guard reproduction.sampleRate == input.sampleRate, reproduction.channels == input.channels,
              reproduction.frameCount == input.frameCount else { throw MediaFailure.invalidAudio }
        // Only this invocation's trusted analysis may fill the process cache.
        // A later Freeze can reuse it without running an FFT on the UI thread.
        try SpectralSound.rememberAnalysis(sound, for: input, detail: detail)
        return AudioReconstruction(original: input, sound: sound, reproduction: reproduction,
                                   comparison: comparison, sourceBytes: source.utf8.count)
    }

    static func renderAudio(_ recipe: AudioRecipe) async throws -> PCMBuffer {
        let source = try MediaDocument.audio(recipe.selfContained()).swiftSource()
        guard case .rendered(let bytes) = try await performMedia(.render(source: source)) else {
            throw MediaFailure.invalidSource
        }
        return try PCMBuffer(wav: bytes)
    }

    /// A cold tool cache is common after a reload. Even when the last step is
    /// a gain or invert and the output is a resource, do all analysis in Wasm
    /// on the worker. No project path crosses that boundary.
    @MainActor static func publication(_ action: MediaAssetAction, document: MediaDocument,
                                       folder: String) async throws -> MediaPublication {
        guard action == .freeze || action == .flatten else {
            return try MediaPublication(action, document: document, folder: folder)
        }
        let bytes: Data
        switch document {
        case .audio(let recipe):
            let ready = recipe.isFrozen ? try recipe.flatten() : recipe
            bytes = try await renderAudio(ready).wav()
        case .image(let recipe):
            let ready = recipe.isFrozen ? try recipe.flatten() : recipe
            bytes = try await renderImage(ready).image.bmp()
        default: throw MediaFailure.invalidSource
        }
        try Task.checkCancellation()
        return try MediaPublication(action, document: document, folder: folder, rendered: bytes)
    }
}

/// Per editor, isolate the expensive parts of a live recipe. Reuse the
/// result only while its entire resolved input and upstream effect list
/// still agree. A change to a downstream fade never retraces an attack.
@MainActor final class BrowserAudioRenderer {
    private struct Stage {
        let input: AudioRecipe
        let detail: SpectralSound.Detail
        let review: AudioReconstruction
    }
    private var recent = [Stage]()
    private var lastPreview: (recipe: AudioRecipe, pcm: PCMBuffer)?

    private func cached(_ input: AudioRecipe, _ detail: SpectralSound.Detail) -> AudioReconstruction? {
        recent.last { $0.input == input && $0.detail == detail }?.review
    }

    func analyze(_ input: PCMBuffer, before: AudioRecipe?, detail: SpectralSound.Detail,
                 progress: (@Sendable (Double) -> Void)? = nil) async throws -> AudioReconstruction {
        let key = try before?.selfContained()
        if let key, let hit = cached(key, detail), hit.original == input { return hit }
        let result = try await BrowserProjectHost.analyzeAudio(input, detail: detail, progress: progress)
        try Task.checkCancellation()
        if let key {
            if recent.count == 3 { recent.removeFirst() }
            recent.append(Stage(input: key, detail: detail, review: result))
        }
        return result
    }

    func render(_ recipe: AudioRecipe) async throws -> PCMBuffer {
        try Task.checkCancellation()
        if let lastPreview, lastPreview.recipe == recipe { return lastPreview.pcm }
        let pcm = try await produce(recipe)
        try Task.checkCancellation()
        lastPreview = (recipe, pcm)
        return pcm
    }

    private func produce(_ recipe: AudioRecipe) async throws -> PCMBuffer {
        let ready = try recipe.selfContained()
        if let frozen = ready.frozen {
            return try await render(AudioRecipe(source: frozen))
        }
        for index in ready.effects.indices.reversed() {
            guard case .reconstruct(let detail) = ready.effects[index] else { continue }
            let prefix = try ready.beforeEffect(at: index)
            let result: AudioReconstruction
            if let hit = cached(prefix, detail) {
                result = hit
            } else {
                let pcm = try await render(prefix)
                result = try await analyze(pcm, before: prefix, detail: detail)
            }
            if index + 1 == ready.effects.count { return result.reproduction }
            let remainder = try ready.replacingReconstruction(with: result.sound, at: index)
            return try await BrowserProjectHost.renderAudio(remainder)
        }
        if case .synthesized = ready.source { return try await BrowserProjectHost.renderAudio(ready) }
        return try ready.render()
    }
}
