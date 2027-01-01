#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import Observation
import ShakerEditor
import ShakerMedia
import SwiftUI

typealias MediaAssetHandler = @MainActor (MediaAssetAction) -> Void

/// The visual editor owns its draft. Let the enclosing window or sheet
/// ask for a decision before dismissing the view that holds it.
@MainActor @Observable final class PendingEditorInput {
    var pending = false
    var asking = false

    func canLeave() -> Bool {
        asking = pending
        return !pending
    }

    func update(_ active: Bool) {
        pending = active
        asking = false
    }
}

/// The host owns revisions, undo and persistence. Each committed action replaces one recipe.
@MainActor struct MediaEditorView: Editor {
    let editing: EditorBinding<MediaDocument>
    let saveAsset: MediaAssetHandler?
    let input: PendingEditorInput?
    let deckHost: DeckCommit.Host?

    init(editing: EditorBinding<MediaDocument>) {
        self.init(editing: editing, saveAsset: nil)
    }

    init(editing: EditorBinding<MediaDocument>, saveAsset: MediaAssetHandler?,
         input: PendingEditorInput? = nil, deckHost: DeckCommit.Host? = nil) {
        self.editing = editing
        self.saveAsset = saveAsset
        self.input = input
        self.deckHost = deckHost
    }

    @ViewBuilder var body: some View {
        switch editing.wrappedValue {
        case .document(let document):
            DocumentEditor(editing: .init(get: {
                if case .document(let current) = editing.wrappedValue { current } else { document }
            }, set: { next in
                if case .document = editing.wrappedValue { editing.wrappedValue = .document(next) }
            }))
        case .spreadsheet(let sheet):
            SpreadsheetEditor(editing: .init(get: {
                if case .spreadsheet(let current) = editing.wrappedValue { current } else { sheet }
            }, set: { next in
                if case .spreadsheet = editing.wrappedValue { editing.wrappedValue = .spreadsheet(next) }
            }), pendingInput: input)
        case .deck(let deck):
            DeckEditor(editing: .init(get: {
                if case .deck(let current) = editing.wrappedValue { current } else { deck }
            }, set: { next in
                if case .deck = editing.wrappedValue { editing.wrappedValue = .deck(next) }
            }), host: deckHost)
        case .image(let recipe):
            MediaImageEditor(editing: .init(get: {
                if case .image(let current) = editing.wrappedValue { current } else { recipe }
            }, set: { next in
                if case .image = editing.wrappedValue { editing.wrappedValue = .image(next) }
            }), saveAsset: saveAsset)
        case .audio(let recipe):
            MediaAudioEditor(editing: .init(get: {
                if case .audio(let current) = editing.wrappedValue { current } else { recipe }
            }, set: { next in
                if case .audio = editing.wrappedValue { editing.wrappedValue = .audio(next) }
            }), saveAsset: saveAsset)
        }
    }
}

@MainActor struct MediaImageEditor: Editor {
    let editing: EditorBinding<ImageRecipe>
    let saveAsset: MediaAssetHandler?
    @Environment(\.liveTraceEnabled) private var liveTraceEnabled
    @State private var crop: MediaCropRequest?
    @State private var trace: TraceRequest?
    @State private var result: TraceResult?
    @State private var editingPaths = false

    init(editing: EditorBinding<ImageRecipe>) {
        self.init(editing: editing, saveAsset: nil)
    }

    init(editing: EditorBinding<ImageRecipe>, saveAsset: MediaAssetHandler?) {
        self.editing = editing
        self.saveAsset = saveAsset
    }

    var body: some View {
        let model = editing.wrappedValue
        Group {
            if let crop, crop.model == model {
                MediaCropEditor(request: crop, editing: editing) { self.crop = nil }
            } else if let trace, liveTraceEnabled, trace.model == model {
                TraceEditor(request: trace, editing: editing, stage: { result = $0 }) { self.trace = nil }
            } else if editingPaths, !model.isFrozen, case .vector(let drawing) = model.source {
                TracePathEditor(model: model, drawing: drawing, editing: editing) { editingPaths = false }
            } else {
                controls(model)
            }
        }
        .onChange(of: model) { _, next in
            crop = nil
            trace = nil
            if case .vector = next.source, !next.isFrozen { return }
            editingPaths = false
        }
    }

    private func imagePreview(_ model: ImageRecipe) async throws -> RGBImage {
        let input: ImageRecipe
        if let result, result.model == model { input = ImageRecipe(source: .vector(result.drawing)) }
        else { input = model }
        let frame = try await TraceResult.render(input)
        try Task.checkCancellation()
        if editing.wrappedValue == model {
            result = frame.drawing.map { TraceResult(model: model, drawing: $0) }
        }
        return frame.image
    }

    private func materialize(_ model: ImageRecipe) async throws -> ImageInput {
        if let result, result.model == model { return .vector(result.drawing) }
        let frame = try await TraceResult.render(model)
        if let drawing = frame.drawing { return .vector(drawing) }
        return .storing(frame.image)
    }

    private func controls(_ model: ImageRecipe) -> some View {
        RecipePanel(editing: editing, saveAsset: saveAsset, renderer: imagePreview,
                    materialize: materialize) { output in
            MediaImagePreview(image: output)
            if let result, result.model == model {
                TraceExporter(drawing: result.drawing)
            }
            if !model.isFrozen {
                HStack {
                    Button("Crop…") { crop = MediaCropRequest(model: model, index: model.effects.count) }
                    if liveTraceEnabled {
                        Button("Live Trace…") { trace = TraceRequest(model: model, index: model.effects.count) }
                            .accessibilityIdentifier("image-live-trace")
                    }
                }
                .disabled(model.effects.count >= 24)
            }
        } source: { input in
            if case let .gradient(w, h, a, b) = input.wrappedValue {
                HStack {
                    Text("Gradient")
                    Spacer()
                    Button("Swap ends") { input.wrappedValue = .gradient(width: w, height: h, first: b, last: a) }
                    Menu("Palette") {
                        Button("Amber") { input.wrappedValue = .gradient(width: w, height: h, first: 0x1E285B, last: 0xFFC260) }
                        Button("Sea") { input.wrappedValue = .gradient(width: w, height: h, first: 0x14285B, last: 0x47E5CA) }
                        Button("Mono") { input.wrappedValue = .gradient(width: w, height: h, first: 0, last: 0xFFFFFF) }
                    }
                }
            } else if case .vector(let drawing) = input.wrappedValue {
                HStack {
                    if drawing.paths.count == 1 { Text("1 vector path") }
                    else { Text("\(drawing.paths.count) vector paths") }
                    Spacer()
                    Button("Edit Paths…") { editingPaths = true }
                        .disabled(drawing.paths.isEmpty)
                        .accessibilityIdentifier("image-edit-paths")
                }
            } else if let path = input.wrappedValue.resourcePath {
                Label(String(path.split(separator: "/").last ?? ""), systemImage: "lock.fill")
                    .editorLabelStyle().font(.caption)
            } else {
                Text("Embedded RGB image")
            }
            MediaImportButton(label: saveAsset == nil ? "Embed Image (up to 64 KiB)…" : "Import Image…", image: true) { data in
                let bmp = try RGBImage.importBMP(data, converting: readMediaImage)
                if let saveAsset { saveAsset(.importSource(bmp)) }
                else { input.wrappedValue = try .embeddingImport(bmp) }
            }
        } add: { effects in
            Button("Crop…") { crop = MediaCropRequest(model: model, index: model.effects.count) }
            if liveTraceEnabled {
                Button("Live Trace…") { trace = TraceRequest(model: model, index: model.effects.count) }
            }
            Button("Brightness") { effects.wrappedValue.append(.brightness(0.1)) }
            Button("Contrast") { effects.wrappedValue.append(.contrast(1.2)) }
            Button("Saturation") { effects.wrappedValue.append(.saturation(0.5)) }
            Button("Invert") { effects.wrappedValue.append(.invert) }
            Button("Mirror") { effects.wrappedValue.append(.mirror) }
            Button("Rotate Right") { effects.wrappedValue.append(.rotateRight) }
        } effect: { index, effect in
            switch effect.wrappedValue {
            case let .crop(x, y, width, height):
                Button("Crop \(width) × \(height)…") {
                    crop = MediaCropRequest(model: model, index: index)
                }.accessibilityLabel("Edit crop at \(x), \(y), \(width) by \(height) pixels")
            case .brightness(let v): MediaSlider("Brightness", v, -1...1) { effect.wrappedValue = .brightness($0) }
            case .contrast(let v): MediaSlider("Contrast", v, 0...3) { effect.wrappedValue = .contrast($0) }
            case .saturation(let v): MediaSlider("Saturation", v, 0...2) { effect.wrappedValue = .saturation($0) }
            case .invert: Text("Invert")
            case .mirror: Text("Mirror")
            case .rotateRight: Text("Rotate Right")
            case .trace:
                if liveTraceEnabled {
                    Button("Edit Live Trace…") { trace = TraceRequest(model: model, index: index) }
                } else { Text("Live Trace") }
            }
        }
    }
}

@MainActor struct MediaAudioEditor: Editor {
    let editing: EditorBinding<AudioRecipe>
    let saveAsset: MediaAssetHandler?
    @Environment(\.reconstructSoundEnabled) private var reconstruction
    @State private var analysis: AudioAnalysisRequest?
    @State private var instrument: PCMBuffer?
    @State private var session = PianoSession()
    @State private var previews = AudioPreviews()

    init(editing: EditorBinding<AudioRecipe>) {
        self.init(editing: editing, saveAsset: nil)
    }

    init(editing: EditorBinding<AudioRecipe>, saveAsset: MediaAssetHandler?) {
        self.editing = editing
        self.saveAsset = saveAsset
    }

    var body: some View {
        let model = editing.wrappedValue
        Group {
            if reconstruction, let analysis, analysis.model == model {
                AudioAnalysisView(request: analysis, editing: editing, previews: previews, session: session) {
                    self.analysis = nil
                }
            } else {
                #if os(WASI) || os(iOS) || os(macOS) || os(Linux)
                if let instrument {
                    RenderedInstrument(buffer: instrument, session: session) { self.instrument = nil }
                } else {
                    controls(model)
                }
                #else
                controls(model)
                #endif
            }
        }
        .onChange(of: model) { _, _ in analysis = nil; instrument = nil }
        .onChange(of: reconstruction) { _, enabled in if !enabled { analysis = nil } }
    }

    private func controls(_ model: AudioRecipe) -> some View {
        RecipePanel(editing: editing, saveAsset: saveAsset, renderer: previews.render,
                    materialize: previews.materialize) { output in
            MediaAudioPreview(audio: output) { sample in
                if editing.wrappedValue == model { instrument = sample }
            }
        } source: { input in
            if case .synthesized(let sound) = input.wrappedValue {
                SynthControls(sound: sound) { input.wrappedValue = .synthesized($0) }
                SynthExport(recipe: model)
            } else if case let .tone(frequency, duration, wave) = input.wrappedValue {
                Picker("Wave", selection: Binding(get: { wave }, set: {
                    input.wrappedValue = .tone(frequency: frequency, duration: duration, wave: $0)
                })) {
                    ForEach(Waveform.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                MediaSlider("Frequency (Hz)", frequency, 20...12_000) {
                    input.wrappedValue = .tone(frequency: $0, duration: duration, wave: wave)
                }
                MediaSlider("Duration (s)", duration, 0.01...20) {
                    input.wrappedValue = .tone(frequency: frequency, duration: $0, wave: wave)
                }
            } else if let path = input.wrappedValue.resourcePath {
                Label(String(path.split(separator: "/").last ?? ""), systemImage: "lock.fill")
                    .editorLabelStyle().font(.caption)
            } else {
                Text("Embedded WAV recording")
            }
            MediaImportButton(label: saveAsset == nil ? "Embed WAV (up to 64 KiB)…" : "Import WAV…", image: false) { data in
                if let saveAsset { saveAsset(.importSource(data)) }
                else { input.wrappedValue = try .embeddingImport(data) }
            }
            if reconstruction {
                AudioAnalysisButtons(model: model) { request in
                    guard editing.wrappedValue == model else { return }
                    analysis = request
                }
            }
        } add: { effects in
            Button("Gain") { effects.wrappedValue.append(.gain(0.75)) }
            Button("Fade In") { effects.wrappedValue.append(.fadeIn(0.1)) }
            Button("Fade Out") { effects.wrappedValue.append(.fadeOut(0.25)) }
            Button("Trim") { effects.wrappedValue.append(.trim(start: 0.1, end: 0.9)) }
            Button("Reverse") { effects.wrappedValue.append(.reverse) }
            if reconstruction {
                Button("Reconstruct Sound…") {
                    analysis = AudioAnalysisRequest(model: model, index: model.effects.count)
                }.accessibilityIdentifier("audio-add-reconstruction")
            }
        } effect: { index, effect in
            switch effect.wrappedValue {
            case .gain(let v): MediaSlider("Gain", v, 0...4) { effect.wrappedValue = .gain($0) }
            case .fadeIn(let v): MediaSlider("Fade in (s)", v, 0.01...max(5, v)) { effect.wrappedValue = .fadeIn($0) }
            case .fadeOut(let v): MediaSlider("Fade out (s)", v, 0.01...max(5, v)) { effect.wrappedValue = .fadeOut($0) }
            case .reverse: Text("Reverse")
            case .reconstruct(let detail):
                if reconstruction {
                    Button("Reconstruct · \(detail.rawValue.capitalized)…") {
                        analysis = AudioAnalysisRequest(model: model, index: index)
                    }.accessibilityIdentifier("audio-reconstruct-\(index)")
                } else {
                    Text("Reconstruct · \(detail.rawValue.capitalized)")
                }
            case let .trim(a, b):
                VStack {
                    MediaSlider("Start", a, 0...b, fraction: true) { effect.wrappedValue = .trim(start: $0, end: b) }
                    MediaSlider("End", b, a...1, fraction: true) { effect.wrappedValue = .trim(start: a, end: $0) }
                }
            }
        }
    }
}

struct MediaSlider: View {
    let label: String
    let value: Double
    let bounds: ClosedRange<Double>
    let fraction: Bool
    let commit: (Double) -> Void
    @State private var pending: Double?

    init(_ label: String, _ value: Double, _ bounds: ClosedRange<Double>, fraction: Bool = false,
         commit: @escaping (Double) -> Void) {
        self.label = label
        self.value = value
        self.bounds = bounds
        self.fraction = fraction
        self.commit = commit
    }

    private var display: String {
        let amount = pending ?? value
        return fraction ? mediaNumber(amount * 100) + "%" : mediaNumber(amount)
    }

    private func set(_ amount: Double) {
        // Write the precision displayed in the control. Trim positions are
        // authored as fractions but shown as percentages.
        let scale = fraction ? 10_000.0 : 100.0
        let rounded = (amount * scale).rounded() / scale
        let next = min(bounds.upperBound, max(bounds.lowerBound, rounded))
        if next != value { commit(next) }
    }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(label)
                Spacer()
                Text(display).monospacedDigit()
            }
            Slider(value: Binding(get: { pending ?? value }, set: { pending = $0 }), in: bounds) { editing in
                if !editing, let next = pending {
                    pending = nil
                    set(next)
                }
            }
            .accessibilityLabel(Text(label))
            .accessibilityValue(Text(display))
            .accessibilityAdjustableAction { direction in
                let step = (bounds.upperBound - bounds.lowerBound) / 100
                switch direction {
                case .increment: set(value + step)
                case .decrement: set(value - step)
                @unknown default: break
                }
            }
        }
    }
}
#endif
