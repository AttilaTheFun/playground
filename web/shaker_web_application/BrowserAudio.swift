import Foundation
import ShakerMedia

extension BrowserProjectHost {
    private struct WorkerFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// A detached Swift task can still occupy the browser's only UI thread.
    /// Use a Web Worker and terminate just this invocation on cancellation.
    private static func performAudio(_ job: AudioJob) async throws -> AudioJob.Reply {
        let id = UUID().uuidString
        let unavailable = WorkerFailure(message: "Couldn’t run the audio processor. Try a shorter sound or reload the app.")
        guard let service else { throw unavailable }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let input = try String(decoding: encoder.encode(job), as: UTF8.self)
        let preview = if case .render = job { true } else { false }
        let reply: AudioJob.Reply
        do {
            let text = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await service.processAudio(id: id, input: input, preview: preview)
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

    static func analyzeAudio(_ wav: Data, detail: SpectralSound.Detail) async throws -> AudioReconstruction {
        let reply = try await performAudio(.analyze(wav: wav, detail: detail.rawValue))
        guard case .analyzed(let source, let result, let comparison) = reply,
              case .audio(let recipe) = try MediaDocument(swiftSource: source),
              case .synthesized(let sound) = recipe.source else { throw MediaFailure.invalidSource }
        return try AudioReconstruction(original: PCMBuffer(wav: wav), sound: sound,
                                       reproduction: PCMBuffer(wav: result), comparison: comparison,
                                       sourceBytes: source.utf8.count)
    }

    static func renderAudio(_ recipe: AudioRecipe) async throws -> PCMBuffer {
        let source = try MediaDocument.audio(recipe).swiftSource()
        guard case .rendered(let bytes) = try await performAudio(.render(source: source)) else {
            throw MediaFailure.invalidSource
        }
        return try PCMBuffer(wav: bytes)
    }
}
