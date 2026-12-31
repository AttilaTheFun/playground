#if canImport(ShakerWorkspace) && canImport(Orbit)
import Foundation
import ShakerWorkspace
import SwiftUI

/// Only a user action authorizes starting a compiler-generated preview.
/// Editing an approved source can refresh it without stopping the app.
struct ProjectCanvas: View {
    typealias Approval = @MainActor (PreviewReview, [URL]) -> Bool

    let folder: SwiftPackageFolder?
    let file: ProjectFile
    let product: String
    let path: String
    let draft: SourceDraft
    let saved: Bool
    let automatic: Bool
    let save: () -> Bool
    let pending: PreviewReview
    let approve: Approval

    @State private var guest = AppleRun(editorGuest: true)
    @State private var previews = [String]()
    @State private var selected = 0
    @State private var prior: String?
    @State private var request = UUID()
    @State private var manual: Selection?
    @State private var active = false
    @State private var building = false
    @State private var message: String?

    private var title: String { previews.indices.contains(selected) ? previews[selected] : "Preview" }

    private struct Selection: Equatable {
        let revision: String
        let index: Int
        let pending: PreviewReview
    }

    private var selection: Selection { Selection(revision: draft.revision, index: selected, pending: pending) }

    private struct Request: Equatable {
        let revision: String
        let index: Int
        let attempt: UUID
        let automatic, ready: Bool
    }

    private var change: Request {
        Request(revision: draft.revision, index: selected, attempt: request,
                automatic: automatic, ready: saved)
    }

    private func start() {
        guard save() else { return }
        manual = selection
        active = true
        request = UUID()
    }

    private func refresh() async {
        let ticket = change
        let snapshot = draft
        let manuallyRequested = manual == selection
        // Pressing Resume only approves the source and preview that were
        // on screen. A different edit must not inherit a pending approval.
        if !manuallyRequested { manual = nil }
        let shouldRun = active && (automatic || manuallyRequested) && saved
        if !shouldRun { building = false }
        do {
            let labels = try await Task.detached {
                try ProjectPreview.previews(snapshot.text).map(\.name)
            }.value
            guard !Task.isCancelled, ticket == change else { return }
            previews = labels
            guard !labels.isEmpty else {
                message = "Add #Preview to this source file to see its SwiftUI view."
                return
            }
            if !labels.indices.contains(selected) { selected = 0; return }
            guard shouldRun else {
                message = automatic ? nil : "Press Resume to preview this edit."
                return
            }
            if prior == snapshot.revision && !manuallyRequested { return }
            if !manuallyRequested { try await Task.sleep(for: .milliseconds(350)) }
            try Task.checkCancellation()
            guard change == ticket else { return }
            manual = nil
            building = true
            defer { if ticket == change { building = false } }
            let (result, inputs) = try await Task.detached(priority: .userInitiated) { [folder, product, file, path, selected] in
                let program = try ProjectProgram(package: folder, product: product, file: file)
                guard program.sources[path]?.elementsEqual(snapshot.text.utf8) == true else {
                    throw ProjectProgram.Issue.changed
                }
                let wasm = try ProjectCompiler.preview(program, path: path, index: selected)
                let inputs = program.sources.keys.map { folder?.root.appendingPathComponent($0) ?? file.file }
                return (wasm, inputs)
            }.value
            guard !Task.isCancelled, ticket == change, active else { return }
            // The compiler revalidates the saved sources. Check the edit
            // tokens again on the main actor before accepting those inputs.
            guard (manuallyRequested || pending.isEmpty), approve(pending, inputs) else {
                throw ProjectProgram.Issue.changed
            }
            guest.start(.init(wasm: result, label: title, projectID: UUID().uuidString, environment: [:]))
            message = nil
            prior = snapshot.revision
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled, ticket == change { message = error.localizedDescription }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if previews.count > 1 {
                    Picker("Preview", selection: Binding(get: { selected }, set: { value in
                        selected = value
                        if pending.isEmpty { start() }
                    })) {
                        ForEach(previews.indices, id: \.self) { i in Text(previews[i]).tag(i) }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("preview-selector")
                } else { Text(verbatim: title).lineLimit(1).accessibilityIdentifier("preview-heading") }
                Spacer()
                if building { ProgressView().controlSize(.small) }
                if guest.current != nil {
                    Button {
                        active = false
                        manual = nil
                        request = UUID()
                        prior = nil
                        guest.stop()
                    } label: { Label("Stop Preview", systemImage: "stop") }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("stop-swiftui-preview")
                }
                Button(guest.current == nil || !automatic ? "Resume" : "Refresh", action: start)
                    .accessibilityIdentifier("start-swiftui-preview")
                    .disabled(building || previews.isEmpty)
            }.padding(10)
            Divider()
            if let message {
                Text(verbatim: (guest.current == nil ? "" : "Previous preview · ") + message)
                    .foregroundStyle(.secondary).font(.callout)
                    .lineLimit(6).textSelection(.enabled).padding(10)
            }
            if guest.current == nil {
                ContentUnavailableView("SwiftUI Preview", systemImage: "rectangle.inset.filled",
                                       description: Text("Resume to build the preview in this file."))
            } else {
                AppleRunSurface(run: guest, onStopped: {})
            }
        }
        .task(id: change) { await refresh() }
        .onDisappear {
            active = false
            manual = nil
            request = UUID()
            guest.stop()
        }
    }
}
#endif
