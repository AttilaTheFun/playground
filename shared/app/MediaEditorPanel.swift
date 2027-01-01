#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import ShakerEditor
@_spi(ShakerAnalysis) import ShakerMedia
import SwiftUI

@MainActor struct RecipePanel<Input: MediaInput, Preview: View, Source: View, Add: View, Effect: View>: View {
    typealias Recipe = MediaRecipe<Input>
    let editing: EditorBinding<Recipe>
    let saveAsset: MediaAssetHandler?
    var renderer: (@MainActor (Recipe) async throws -> Input.Output)? = nil
    var materialize: (@MainActor (Recipe) async throws -> Input)? = nil
    @ViewBuilder let preview: (Input.Output) -> Preview
    @ViewBuilder let source: (Binding<Input>) -> Source
    @ViewBuilder let add: (Binding<[Input.Effect]>) -> Add
    @ViewBuilder let effect: (Int, Binding<Input.Effect>) -> Effect

    @State private var output: (model: Recipe, value: Input.Output)?
    @State private var issue: String?
    @State private var flattening: Recipe?
    @State private var baking: MediaAssetAction?
    #if canImport(ShakerToolRunner) || os(WASI)
    @Environment(\.packageTools) private var packageTools
    #endif

    private func commit(_ current: Recipe, _ update: () throws -> Recipe) {
        guard editing.wrappedValue == current else {
            issue = "The recipe changed. Try the edit again."
            return
        }
        do {
            let next = try update()
            if next != current { editing.wrappedValue = next }
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    private func save(_ action: MediaAssetAction, for current: Recipe) {
        guard editing.wrappedValue == current else {
            issue = "The recipe changed. Try the edit again."
            return
        }
        if !current.keepsModel, let saveAsset {
            issue = nil
            saveAsset(action)
        } else {
            baking = action
        }
    }

    private func prepare(_ action: MediaAssetAction, model: Recipe) async throws -> Recipe {
        #if os(WASI)
        if model.isFrozen { return try model.flatten() }
        guard let materialize else { throw MediaFailure.invalidSource }
        let result = try await materialize(model)
        let frozen = try model.freezing(result)
        return try action == .freeze ? frozen : frozen.flatten()
        #else
        return try await officeFileWork {
            try action == .freeze ? model.freeze() : model.flatten()
        }
        #endif
    }

    var body: some View {
        let model = editing.wrappedValue
        let effects = Binding(get: { model.effects }, set: { values in
            commit(model) { try model.replacing(effects: values) }
        })
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let output, output.model == model {
                    preview(output.value)
                } else if renderer != nil && issue == nil {
                    if Input.self == AudioInput.self { MediaAudioPreview(audio: nil) }
                    else { ProgressView().frame(height: 340) }
                }
                if let issue { Text(issue).foregroundStyle(.red) }
                #if canImport(ShakerToolRunner) || os(WASI)
                if !model.isFrozen, let packageTools {
                    PackageToolMenu(access: packageTools, model: model) { bytes in
                        guard editing.wrappedValue == model else { return }
                        if let saveAsset {
                            saveAsset(.importSource(bytes))
                        } else {
                            commit(model) { try model.replacing(source: Input.embeddingImport(bytes)) }
                        }
                    }
                    .id(packageTools.revision)
                }
                #endif
                if let pending = flattening, pending == model {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.keepsModel
                            ? "Replace the input and effects with the editable Swift result? Original files stay unchanged."
                            : "Replace the recipe’s input and effects with the rendered asset? Original files stay unchanged.")
                        HStack {
                            Button("Cancel") { flattening = nil }
                            Button("Flatten", role: .destructive) {
                                flattening = nil
                                save(.flatten, for: pending)
                            }
                        }
                    }
                } else {
                    HStack {
                        Button(model.isFrozen ? "Unfreeze" : "Freeze") {
                            if model.isFrozen { commit(model) { model.unfreeze() } }
                            else { save(.freeze, for: model) }
                        }
                        Button("Flatten…") { flattening = model }
                        if model.isFrozen { Label("Frozen", systemImage: "lock.fill").editorLabelStyle() }
                        if baking != nil { ProgressView() }
                    }
                }
                if model.isFrozen {
                    Text("Unfreeze to edit the original recipe. Flatten replaces the recipe with its rendered result.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if model.keepsModel {
                    Text("Freeze keeps the original recipe. Flatten keeps just the editable result in Swift.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if saveAsset != nil {
                    Text("Freeze and Flatten save a new resource file. Undo keeps the file.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !model.isFrozen {
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        source(Binding(get: { model.source }, set: { next in
                            commit(model) { try model.replacing(source: next) }
                        }))
                        Divider()
                        HStack {
                            Text("Effects").font(.headline)
                            Spacer()
                            Menu("Add Effect") { add(effects) }.disabled(model.effects.count >= 24)
                        }
                        ForEach(Array(model.effects.indices), id: \.self) { i in
                            HStack {
                                effect(i, Binding(get: { model.effects[i] }, set: { value in
                                    effects.wrappedValue[i] = value
                                }))
                                Spacer()
                                Button { effects.wrappedValue.swapAt(i, i - 1) } label: {
                                    Image(systemName: "arrow.up")
                                }.disabled(i == 0).accessibilityLabel("Move effect up")
                                Button { effects.wrappedValue.swapAt(i, i + 1) } label: {
                                    Image(systemName: "arrow.down")
                                }.disabled(i + 1 == model.effects.count).accessibilityLabel("Move effect down")
                                Button { effects.wrappedValue.remove(at: i) } label: {
                                    Image(systemName: "trash")
                                }.accessibilityLabel("Remove effect")
                            }
                            Divider()
                        }
                    }
                }
            }
            .padding()
        }
        .onChange(of: model) { _, _ in
            flattening = nil
            baking = nil
        }
        .disabled(baking != nil)
        .task(id: baking) { [baking] in
            guard let baking else { return }
            do {
                let result = try await prepare(baking, model: model)
                try Task.checkCancellation()
                guard self.baking == baking else { return }
                commit(model) { result }
            } catch {
                guard !Task.isCancelled, self.baking == baking else { return }
                issue = error.localizedDescription
            }
            self.baking = nil
        }
        .task(id: model) {
            do {
                let result: Input.Output
                if let renderer {
                    result = try await renderer(model)
                } else {
                    result = try await Task.detached { try model.render() }.value
                }
                guard !Task.isCancelled else { return }
                output = (model, result)
                issue = nil
            } catch {
                guard !Task.isCancelled else { return }
                output = nil
                issue = error.localizedDescription
            }
        }
    }
}
#endif
