#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

@MainActor func audioPreview(_ recipe: AudioRecipe) async throws -> PCMBuffer {
    #if os(WASI)
    if !recipe.isFrozen, case .synthesized = recipe.source {
        return try await BrowserProjectHost.renderAudio(recipe)
    }
    #endif
    let work = Task.detached(priority: .userInitiated) { try recipe.render() }
    return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
}

struct AudioAnalysisRequest: Sendable {
    let model: AudioRecipe
    let wav: Data?

    @MainActor func analyze(_ detail: SpectralSound.Detail) async throws -> AudioReconstruction {
        #if os(WASI)
        return try await BrowserProjectHost.analyzeAudio(wav ?? model.renderInput().wav(), detail: detail)
        #else
        let work = Task.detached(priority: .userInitiated) {
            let input = try wav.map { try PCMBuffer(wav: $0) } ?? model.renderInput()
            return try AudioReconstruction.analyze(input, detail: detail)
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        #endif
    }
}

struct AudioAnalysisButtons: View {
    let model: AudioRecipe
    let review: (AudioAnalysisRequest) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Resynthesis").font(.headline)
            Text("Turn a sample into editable tones and noise. Compare before replacing the input. The WAV stays on this device.")
                .font(.caption).foregroundStyle(.secondary)
            MediaImportButton(label: "Analyze WAV…", image: false) { bytes in
                guard bytes.count <= MediaDocument.resourceByteLimit else { throw MediaFailure.limit }
                review(.init(model: model, wav: bytes))
            }
            switch model.source {
            case .synthesized: EmptyView()
            default:
                Button("Analyze Current Input") { review(.init(model: model, wav: nil)) }
                    .accessibilityIdentifier("audio-analyze-input")
            }
            Text("Mono or stereo WAV up to 4 MiB and 1.2 million samples total.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

@MainActor struct AudioAnalysisView: View {
    let request: AudioAnalysisRequest
    let editing: EditorBinding<AudioRecipe>
    let dismiss: () -> Void
    @State private var detail = SpectralSound.Detail.balanced
    @State private var listenToOriginal = false
    @State private var result: AudioReconstruction?
    @State private var errorMessage: String?

    private func apply(_ review: AudioReconstruction) {
        guard editing.wrappedValue == request.model else {
            errorMessage = "The input changed. Cancel and analyze the new input."
            return
        }
        do {
            let next = try request.model.replacing(source: .synthesized(review.sound))
            editing.wrappedValue = next
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button("Cancel", action: dismiss).accessibilityIdentifier("audio-cancel-analysis")
                    Spacer()
                    if let result {
                        Button("Use Synth") { apply(result) }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("audio-use-synth")
                    }
                }
                Text("Resynthesis").font(.title2)
                Picker("Detail", selection: Binding(get: { detail }, set: { next in
                    guard detail != next else { return }
                    result = nil
                    errorMessage = nil
                    detail = next
                })) {
                    ForEach(SpectralSound.Detail.allCases, id: \.self) { level in
                        Text(level.rawValue.capitalized).tag(level)
                    }
                }.pickerStyle(.segmented)
                Text("Up to \(detail.voices) tones per channel. Higher detail can produce more Swift code.")
                    .font(.caption).foregroundStyle(.secondary)
                if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
                if let result {
                    comparison(result)
                } else if errorMessage == nil {
                    ProgressView("Analyzing audio…")
                }
            }
            .padding()
        }
        .task(id: detail) { [detail] in
            do {
                let review = try await request.analyze(detail)
                try Task.checkCancellation()
                guard detail == self.detail else { return }
                result = review
            } catch {
                guard !Task.isCancelled, detail == self.detail else { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    @ViewBuilder private func comparison(_ review: AudioReconstruction) -> some View {
        Picker("Listen to", selection: $listenToOriginal) {
            Text("Original").tag(true)
            Text("Synth").tag(false)
        }.pickerStyle(.segmented)
        MediaAudioPreview(audio: listenToOriginal ? review.original : review.reproduction)
        Text(review.sound.summary).font(.headline)
        let measurement = review.comparison
        VStack(alignment: .leading, spacing: 6) {
            switch measurement.bandMatch {
            case .close: Text("Close frequency match").bold()
            case .similar: Text("Similar frequency balance").bold()
            case .loose:
                Text("Loose frequency match").bold()
                Text(detail == .detailed
                    ? "Compare by ear. Cancel to keep your current input."
                    : "Try Detailed or cancel to keep your current input.")
            }
            Text("Energy across frequency bands differs by \(mediaNumber(measurement.bandDifference * 100))%. Speech, noise and complex sounds can still sound different.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Divider()
        Text("Compare both inputs before effects. Use Synth writes editable Swift and keeps your effects. The original WAV stays untouched.")
            .font(.footnote)
    }
}

extension SpectralSound {
    var summary: String {
        let waves = partials.count == 1 ? "1 tone" : "\(partials.count) tones"
        let bands = noise.count == 1 ? "1 noise band" : "\(noise.count) noise bands"
        return waves + " · " + bands
    }
}
#endif
