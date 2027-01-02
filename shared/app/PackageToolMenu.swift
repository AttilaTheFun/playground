#if canImport(ShakerEditor) && canImport(ShakerMedia) && (os(WASI) || canImport(ShakerToolRunner))
import Foundation
import ShakerEditor
import ShakerEditorDescription
import ShakerMedia
import SwiftUI
#if canImport(ShakerToolRunner)
import ShakerToolRunner
import ShakerWorkspace
#endif

@MainActor struct PackageToolMenu<Input: MediaInput>: View {
    let access: PackageToolAccess
    let model: MediaRecipe<Input>
    let use: @MainActor (Data) -> Bool
    @State private var selected: ToolCatalog.Entry?

    private var choices: [ToolCatalog.Entry] {
        let type = Input.self == ImageInput.self ? "RGBImage" : "PCMBuffer"
        return access.entries.filter { $0.registration.input == type }
    }

    var body: some View {
        if let selected {
            PackageToolReview(entry: selected, access: access, model: model, use: use,
                              close: { self.selected = nil })
        } else if !choices.isEmpty {
            Menu("Package Tools") {
                ForEach(choices) { choice in
                    Button(choice.registration.name) { selected = choice }
                }
            }
        }
    }
}

/// A module can describe its controls before receiving a copy of the input.
/// A separate, explicit action saves the reviewed output to the document.
@MainActor private struct PackageToolReview<Input: MediaInput>: View {
    let entry: ToolCatalog.Entry
    let access: PackageToolAccess
    let model: MediaRecipe<Input>
    let use: @MainActor (Data) -> Bool
    let close: @MainActor () -> Void

    private enum Step { case inspect, preview, apply }
    private struct Work: Identifiable {
        let id = UUID()
        let step: Step
    }

    @State private var runner = ToolRunner()
    @State private var work: Work?
    @State private var module: ToolModule?
    @State private var fields: [ToolSetting] = []
    @State private var values: [String: String] = [:]
    @State private var result: (bytes: Data, value: Input.Output)?
    @State private var message: String?
    @State private var changed = false

    var body: some View {
        VStack(spacing: 10) {
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(verbatim: entry.registration.name).font(.headline)
                    Spacer()
                    Button("Close") { work = nil; close() }
                }
                Text(verbatim: entry.id).font(.caption).foregroundStyle(.secondary)
                if changed {
                    Text("The project changed. Close the editor and reopen it to review this tool again.")
                } else if let module {
                    ToolFields(fields: fields, values: Binding(get: { values }, set: { next in
                        guard values != next else { return }
                        values = next
                        work = nil
                        result = nil
                        message = nil
                    }))
                    .disabled(work != nil)
                    Text("Preview sends the input before effects to this tool. Only this input and the settings are shared.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let result {
                        Text("Result before effects").font(.subheadline)
                        if let image = result.value as? RGBImage {
                            MediaImagePreview(image: image)
                        } else if let audio = result.value as? PCMBuffer {
                            MediaAudioPreview(audio: audio)
                        }
                        Text("Use Result replaces the input, keeps the effects and leaves the original file intact.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Use Result") { start(.apply) }.disabled(work != nil)
                    } else {
                        Button("Preview") { start(.preview) }.disabled(work != nil)
                    }
                    Text(verbatim: "\(module.name) · \(module.data.count) bytes")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let path = entry.artifactPath {
                    Text(verbatim: path).font(.caption)
                    Text("Inspect runs this package’s WebAssembly module to load its controls. It receives no media yet.")
                    Button("Inspect Controls") { start(.inspect) }.disabled(work != nil)
                } else {
                    Text(verbatim: "Add Resources/\(entry.registration.product)/\(entry.registration.type).wasm to enable this tool.")
                    #if os(WASI)
                    Text("Open a Swift ZIP to include the module. Browser folder imports include only Swift files.")
                        .font(.caption).foregroundStyle(.secondary)
                    #endif
                }
                if work != nil {
                    HStack {
                        ProgressView()
                        Button("Cancel") { work = nil }
                    }
                }
                if let message { Text(verbatim: message).foregroundStyle(.red) }
            }
        }
        .task(id: work?.id) {
            guard let work else { return }
            await perform(work)
        }
        .onChange(of: model) { _, _ in invalidate() }
        .onChange(of: access.revision) { _, _ in invalidate() }
        .onDisappear { work = nil }
    }

    // Keep the reason for refusing the preview visible until Close, even
    // if the project changes immediately before the edit reaches its binding.
    private func invalidate() {
        work = nil
        result = nil
        module = nil
        message = nil
        changed = true
    }

    private func start(_ step: Step) {
        message = nil
        work = Work(step: step)
    }

    private func perform(_ job: Work) async {
        func current() -> Bool { !Task.isCancelled && work?.id == job.id }
        defer { if work?.id == job.id { work = nil } }
        do {
            switch job.step {
            case .inspect:
                let artifact = try await access.read(entry)
                guard current() else { return }
                let controls = try await runner.inspect(module: artifact, entry: entry)
                guard current() else { return }
                values = Dictionary(uniqueKeysWithValues: controls.map { ($0.name, $0.defaultValue) })
                fields = controls
                module = artifact
            case .preview:
                guard let module else { return }
                let settings = values
                let request = try await officeFileWork { [model, entry] in
                    let value = try model.renderInput()
                    let bytes: Data
                    if let image = value as? RGBImage { bytes = image.bmp() }
                    else if let audio = value as? PCMBuffer { bytes = audio.wav() }
                    else { throw ToolModule.Failure.unsupported }
                    return try ToolRequest(entry: entry, input: bytes, settings: settings)
                }
                guard current() else { return }
                try await access.approved(module)
                guard current() else { return }
                let data = try await runner.process(module: module, request: request)
                let frame = try await officeFileWork { try Input.decodingResource(data).render([]) }
                guard current(), values == settings else { return }
                result = (data, frame)
            case .apply:
                guard let module, let result else { return }
                try await access.approved(module)
                guard current() else { return }
                guard use(result.bytes) else { throw ToolModule.Failure.changed }
                close()
            }
        } catch {
            guard current() else { return }
            if error as? ToolModule.Failure == .changed {
                invalidate()
            } else {
                result = nil
                message = error.localizedDescription
            }
        }
    }
}
#endif
