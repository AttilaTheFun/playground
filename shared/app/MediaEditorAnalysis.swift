#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import ShakerEditor
import ShakerMedia
import ShakerTools
import SwiftUI

/// A user-selected WAV is a one-off input. A live transformation has
/// an exact position in an existing recipe, including its upstream steps.
struct AudioAnalysisRequest: Sendable {
    let model: AudioRecipe
    let wav: Data?
    let index: Int

    init(model: AudioRecipe, wav: Data? = nil, index: Int = 0) {
        self.model = model
        self.wav = wav
        self.index = index
    }

    var initialDetail: SpectralSound.Detail {
        if wav == nil, model.effects.indices.contains(index), case .reconstruct(let value) = model.effects[index] {
            return value
        }
        return .compact
    }

    struct Input: Sendable {
        let pcm: PCMBuffer
        let before: AudioRecipe?
    }

    @MainActor func input(using previews: AudioPreviews) async throws -> Input {
        if let wav { return try Input(pcm: PCMBuffer(wav: wav), before: nil) }
        let prefix = try model.beforeEffect(at: index)
        return try await Input(pcm: previews.render(prefix), before: prefix)
    }
}

/// One renderer per open audio editor. A canceled preview can neither
/// commit a source change nor replace a later comparison.
@MainActor final class AudioPreviews {
    #if os(WASI)
    private let worker = BrowserAudioRenderer()
    #endif

    func render(_ recipe: AudioRecipe) async throws -> PCMBuffer {
        #if os(WASI)
        return try await worker.render(recipe)
        #else
        let work = Task.detached(priority: .userInitiated) { try recipe.render() }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        #endif
    }

    func materialize(_ recipe: AudioRecipe) async throws -> AudioInput {
        #if os(WASI)
        if case .reconstruct(let detail) = recipe.effects.last {
            let prefix = try recipe.beforeEffect(at: recipe.effects.count - 1)
            let samples = try await worker.render(prefix)
            let value = try await worker.analyze(samples, before: prefix, detail: detail)
            return .synthesized(value.sound)
        }
        if recipe.effects.isEmpty, case .synthesized = recipe.source { return recipe.source }
        return .storing(try await worker.render(recipe))
        #else
        return try await officeFileWork { try recipe.flatten().source }
        #endif
    }

    func compare(_ input: AudioAnalysisRequest.Input, using tool: ReconstructSound,
                 progress: @escaping @Sendable (Double) -> Void) async throws -> AudioReconstruction {
        #if os(WASI)
        return try await worker.analyze(input.pcm, before: input.before, detail: tool.detail, progress: progress)
        #else
        let sound = try await tool.preview(input: input.pcm, progress: progress)
        let work = Task.detached(priority: .userInitiated) {
            try AudioReconstruction.compare(input.pcm, sound: sound)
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
            Text("Turn a sample into editable tones and noise. Compare and play before applying. The WAV stays on this device.")
                .font(.caption).foregroundStyle(.secondary)
            MediaImportButton(label: "Analyze WAV…", image: false) { bytes in
                guard bytes.count <= MediaDocument.resourceByteLimit else { throw MediaFailure.limit }
                review(.init(model: model, wav: bytes))
            }
            switch model.source {
            case .synthesized: EmptyView()
            default:
                Button("Analyze Current Input") { review(.init(model: model)) }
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
    let previews: AudioPreviews
    let session: PianoSession
    let dismiss: () -> Void

    private struct Run: Equatable {
        let detail: SpectralSound.Detail
        let attempt: Int
    }

    @State private var detail: SpectralSound.Detail
    @State private var attempt = 0
    @State private var progress: Double = 0
    @State private var input: AudioAnalysisRequest.Input?
    @State private var results: [SpectralSound.Detail: AudioReconstruction] = [:]
    @State private var auditionID = 0
    @State private var listenToOriginal = false
    @State private var instrument = false
    @State private var errorMessage: String?

    init(request: AudioAnalysisRequest, editing: EditorBinding<AudioRecipe>,
         previews: AudioPreviews, session: PianoSession, dismiss: @escaping () -> Void) {
        self.request = request
        self.editing = editing
        self.previews = previews
        self.session = session
        self.dismiss = dismiss
        _detail = State(initialValue: request.initialDetail)
    }

    private var result: AudioReconstruction? { results[detail] }
    private var run: Run { Run(detail: detail, attempt: attempt) }

    private func review(_ run: Run) async {
        guard results[run.detail] == nil else { return }
        progress = 0
        do {
            let sample: AudioAnalysisRequest.Input
            if let input { sample = input }
            else {
                sample = try await request.input(using: previews)
                try Task.checkCancellation()
                guard run == self.run else { return }
                input = sample
            }
            let (updates, sink) = AsyncStream<Double>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let reader = Task { @MainActor in
                for await fraction in updates {
                    guard !Task.isCancelled, run == self.run, result == nil else { return }
                    // The last step renders and measures the fitted sound.
                    progress = fraction * 0.95
                    do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                }
            }
            defer { sink.finish(); reader.cancel() }
            let value = try await previews.compare(sample, using: ReconstructSound(detail: run.detail)) {
                sink.yield($0)
            }
            try Task.checkCancellation()
            guard run == self.run, editing.wrappedValue == request.model else { return }
            results[run.detail] = value
        } catch {
            guard !Task.isCancelled, run == self.run else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func select(_ level: SpectralSound.Detail) {
        guard detail != level || listenToOriginal else { return }
        errorMessage = nil
        listenToOriginal = false
        if results[level] == nil { auditionID &+= 1 }
        detail = level
    }

    private func apply(_ level: SpectralSound.Detail, live: Bool) {
        guard level == detail, let review = results[level] else { return }
        guard editing.wrappedValue == request.model else {
            errorMessage = "The input changed. Cancel and analyze the new input."
            return
        }
        do {
            let next: AudioRecipe
            if live {
                guard request.wav == nil else { throw MediaFailure.invalidSource }
                next = try request.model.reconstructing(level, at: request.index)
            } else if request.wav != nil {
                next = try request.model.replacing(source: .synthesized(review.sound))
            } else {
                next = try request.model.replacingReconstruction(with: review.sound, at: request.index)
            }
            // The browser saves asynchronously. Let the editor's model
            // change close this panel so it never reopens the old preview
            // while the new source is being written.
            if next == request.model { dismiss() }
            else { editing.wrappedValue = next }
        } catch { errorMessage = error.localizedDescription }
    }

    private func context(for input: PCMBuffer) -> ToolContext {
        let tool = EditorBinding(get: { ReconstructSound(detail: detail) }, set: { select($0.detail) })
        let selected = detail
        return ToolContext(tool: tool, input: input, output: result?.sound,
                           isRunning: result == nil && errorMessage == nil, progress: result == nil ? progress : 1,
                           errorMessage: result == nil ? errorMessage : nil,
                           onRun: { retry() }, onCancel: { dismiss() }, onApply: { apply(selected, live: false) })
    }

    private func retry() { errorMessage = nil; attempt &+= 1 }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let input {
                        reviewPanel(context(for: input.pcm), width: proxy.size.width)
                    } else {
                        Button("Cancel", action: dismiss).accessibilityIdentifier("audio-cancel-analysis")
                        if let errorMessage {
                            Text(verbatim: errorMessage).foregroundStyle(.red)
                            Button("Try Again", action: retry)
                        } else {
                            ProgressView("Preparing audio…")
                        }
                    }
                }
                .padding()
            }
        }
        .task(id: run) { [run] in await review(run) }
    }

    @ViewBuilder private func reviewPanel(_ context: ToolContext, width: CGFloat) -> some View {
        HStack {
            Button("Cancel") { context.cancel() }.accessibilityIdentifier("audio-cancel-analysis")
            Spacer()
            if context.output(for: ReconstructSound.self) != nil {
                let level = detail
                if request.wav == nil {
                    Button("Keep Live") { apply(level, live: true) }
                        .accessibilityHint(Text("Keep the original input and add an editable reconstruction"))
                        .accessibilityIdentifier("audio-keep-live")
                }
                Button("Use Synth") { context.apply() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint(Text("Replace the input and earlier effects with the \(level.rawValue) synth"))
                    .accessibilityIdentifier("audio-use-synth")
            }
        }.lineLimit(1).minimumScaleFactor(0.78)
        HStack {
            Text("Resynthesis").font(.title2)
            #if os(iOS) || os(macOS) || os(Linux) || os(WASI)
            Spacer()
            Button(instrument ? "Waveform" : "Keyboard") { instrument.toggle() }
                .disabled(result == nil).accessibilityIdentifier("audio-instrument")
            #endif
        }
        if !instrument {
            ReconstructSound(detail: detail).environment(\.toolContext, context)
        } else if results.count < SpectralSound.Detail.allCases.count {
            Text("Choose Waveform to prepare more versions.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let result {
            let pcmBytes = result.original.samples.count * MemoryLayout<Int16>.size
            let ratio = 100 * Double(result.sourceBytes) / Double(pcmBytes)
            let fit = result.comparison.waveform
            Text("\(AuditionLevels.score(fit.match)) · \(result.sourceBytes) bytes · \(mediaNumber(ratio))% of decoded PCM")
                .font(.caption).accessibilityIdentifier("audio-source-size")
            if fit.addedNoise.score < 0.99 {
                let noise = fit.addedNoise
                Text("You may hear extra background noise from \(mediaNumber(noise.start)) to \(mediaNumber(noise.start + noise.duration)) seconds.")
                    .font(.footnote).accessibilityIdentifier("audio-noise-region")
            }
        }
        Text(detail == .compact
            ? "Compact keeps the strongest parts of the sound in a smaller Swift file."
            : "Up to \(detail.voices + 12) tones per channel.")
            .font(.caption).foregroundStyle(.secondary)
        if let errorMessage { Text(verbatim: errorMessage).foregroundStyle(.red) }
        if let result { comparison(result, width: width) }
        else if context.isRunning {
            Text("Analyzing audio…")
            ProgressView(value: context.progress)
                .accessibilityLabel(Text("Analysis progress"))
                .accessibilityIdentifier("audio-analysis-progress")
        }
        else { Button("Try Again") { context.run() } }
    }

    private func waveformLabel(_ waveform: ReconstructionScore) -> String {
        if waveform.exact { return "100% · Every sample matches" }
        return "\(AuditionLevels.percent(waveform.score)) waveform match"
    }

    @ViewBuilder private func comparison(_ review: AudioReconstruction, width: CGFloat) -> some View {
        #if os(Android) || os(Windows)
        Picker("Listen to", selection: $listenToOriginal) {
            Text("Original").tag(true)
            Text("Synth").tag(false)
        }.pickerStyle(.segmented)
        MediaAudioPreview(audio: listenToOriginal ? review.original : review.reproduction)
        #else
        player(review, width: width)
        MediaAudioInfo(audio: listenToOriginal ? review.original : review.reproduction)
        #endif
        Text(review.sound.summary).font(.headline)
        let measurement = review.comparison
        VStack(alignment: .leading, spacing: 6) {
            Text(waveformLabel(measurement.waveform)).bold().accessibilityIdentifier("audio-waveform-match")
            if !measurement.waveform.exact {
                let noise = measurement.waveform.addedNoise
                Text("\(AuditionLevels.percent(noise.score)) noise check")
                    .accessibilityIdentifier("audio-noise-check")
                Text("Match uses the lower of two scores. One compares every sample. The other checks for added background noise in the worst 0.3 seconds.")
                    .font(.caption).foregroundStyle(.secondary)
                switch measurement.bandMatch {
                case .close: Text("Close frequency match")
                case .similar: Text("Similar frequency balance")
                case .loose: Text("Loose frequency match")
                }
                Text("Energy across frequency bands differs by \(mediaNumber(measurement.bandDifference * 100))%.")
                    .font(.caption).foregroundStyle(.secondary)
                if detail != .detailed, measurement.waveform.match < 0.99 {
                    Text("Try Detailed and compare by ear.").font(.footnote)
                }
            }
        }
        Divider()
        if request.wav != nil {
            Text("Use Synth replaces the input with editable Swift and keeps your effects. To keep a WAV live, import it first, then choose Analyze Current Input.")
                .font(.footnote)
        } else {
            Text("Keep Live preserves the input and effect chain. Use Synth replaces the input and earlier effects with editable Swift. Both keep later effects and leave your files untouched.")
                .font(.footnote)
        }
    }

    #if os(iOS) || os(macOS) || os(Linux) || os(WASI)
    // Only deliberate requests start analysis. Keep computed versions aligned
    // while switching sounds under a loop or a recorded performance.
    @ViewBuilder private func player(_ review: AudioReconstruction, width: CGFloat) -> some View {
        let available = SpectralSound.Detail.allCases.filter { results[$0] != nil }
        let versions = available.compactMap { results[$0] }
        let selected = available.firstIndex(of: detail).map { $0 + 1 } ?? 0
        let current = listenToOriginal ? 0 : selected
        let labels = ["Original"] + available.map { $0.rawValue.capitalized }
        let buffers = [review.original] + versions.map(\.reproduction)
        let scores: [Double?] = [nil] + versions.map { $0.comparison.waveform.match }
        let choose: (Int) -> Void = { version in
            if version == 0 { listenToOriginal = true }
            else if available.indices.contains(version - 1) { select(available[version - 1]) }
        }
        if instrument {
            Piano(labels: labels, buffers: buffers, scores: scores, knownPitch: nil, sustain: false,
                  width: max(224, min(width - 32, 880)), short: width >= 768, session: session,
                  version: Binding(get: {
                      if listenToOriginal { return 0 }
                      return available.firstIndex(of: detail).map { $0 + 1 } ?? 0
                  }, set: choose))
                .id(auditionID).frame(maxWidth: .infinity)
        } else {
            AuditionView(labels: labels, buffers: buffers, scores: scores, initialVersion: current,
                         shortcuts: true, onVersion: choose)
                .id(auditionID)
        }
    }
    #endif
}

#if os(WASI) || os(iOS) || os(macOS) || os(Linux)
struct RenderedInstrument: View {
    let buffer: PCMBuffer
    let session: PianoSession
    let dismiss: () -> Void

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        Text("Keyboard").font(.title2)
                        Spacer()
                        Button("Done", action: dismiss)
                            .accessibilityIdentifier("audio-keyboard-done")
                    }
                    Piano(labels: ["Preview"], buffers: [buffer], scores: [nil], knownPitch: nil,
                          sustain: false, width: max(224, min(proxy.size.width - 32, 880)),
                          short: false, session: session, version: .constant(0))
                }
                .padding()
            }
        }
    }
}
#endif

extension SpectralSound {
    var summary: String {
        let waves = partials.count == 1 ? "1 tone" : "\(partials.count) tones"
        let bands = noise.count == 1 ? "1 noise band" : "\(noise.count) noise bands"
        return waves + " · " + bands
    }
}
#endif
