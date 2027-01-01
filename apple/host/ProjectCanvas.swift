#if canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace
import SwiftUI

/// Only a user action authorizes starting a compiler-generated preview.
/// Editing an approved source can refresh it without stopping the app.
struct ProjectCanvas: View {
    typealias Approval = @MainActor (PreviewReview, [URL]) -> Bool

    /// One parse feeds both the source gutter and the pane. Ignore a result
    /// as soon as its buffer changes, including while typing or undoing.
    struct Listing: Sendable {
        let revision: String
        let choices: [ProjectPreview.Choice]
        let failure: String?

        init(_ draft: SourceDraft) {
            revision = draft.revision
            do {
                choices = try ProjectPreview.choices(in: draft.text)
                failure = nil
            } catch {
                choices = []
                failure = error.localizedDescription
            }
        }
    }

    struct Launch: Equatable, Sendable {
        let revision: String
        let index: Int
    }

    private struct Displayed: Sendable {
        let launch: Launch
        let program: ProjectProgram
        let inputScan: UUID
    }

    let folder: SwiftPackageFolder?
    let file: ProjectFile
    let path: String
    let draft: SourceDraft
    let inputScan: UUID
    let listing: Listing?
    @Binding var launch: Launch?
    let saved: Bool
    let automatic: Bool
    let save: () -> Bool
    let pending: PreviewReview
    let approve: Approval

    @State private var guest = AppleRun(editorGuest: true)
    @State private var selected = 0
    @Environment(\.scenePhase) private var phase
    @State private var prior: Displayed?
    @State private var approvedNames = [String]()
    @State private var request = UUID()
    @State private var manual: Selection?
    @State private var active = false
    @State private var building = false
    @State private var message: String?

    private var previews: [ProjectPreview.Choice] { listing?.choices ?? [] }
    private var title: String { previews.indices.contains(selected) ? previews[selected].label : "Preview" }

    private struct Selection: Equatable {
        let revision: String
        let index: Int
        let inputScan: UUID
        let pending: PreviewReview
    }

    private var selection: Selection {
        Selection(revision: draft.revision, index: selected, inputScan: inputScan, pending: pending)
    }

    private struct Request: Equatable {
        let selection: Selection
        let attempt: UUID
        let automatic, ready, scanned: Bool
    }

    private var change: Request {
        Request(selection: selection, attempt: request, automatic: automatic, ready: saved, scanned: listing != nil)
    }

    private func choose(_ index: Int) {
        guard previews.indices.contains(index) else { return }
        selected = index
        // A gutter press or picker change selects the declaration. Only
        // Resume can approve an edit-only change to it or its companions.
        if pending.isEmpty { start() }
        else { active = false; manual = nil; request = UUID() }
    }

    private func start() {
        guard previews.indices.contains(selected), save() else { return }
        approvedNames = previews.map(\.name)
        manual = selection
        active = true
        request = UUID()
    }

    private func refresh() async {
        let ticket = change
        let snapshot = draft
        building = false
        guard let listing else { return }
        guard !previews.isEmpty else {
            active = false
            manual = nil
            message = listing.failure ?? "Add #Preview to this source file to see its SwiftUI view."
            return
        }
        // Never fall through to a different body when declarations are
        // removed, renamed or reordered under an active selection.
        if !previews.indices.contains(selected) || (active && approvedNames != previews.map(\.name)) {
            active = false
            manual = nil
            if !previews.indices.contains(selected) { selected = 0 }
            message = "Previews changed. Choose a preview and press Resume."
            return
        }
        let manuallyRequested = manual == selection
        // Pressing Resume only approves the source and preview that were
        // on screen. A different edit must not inherit a pending approval.
        if !manuallyRequested { manual = nil }
        let shouldRun = active && ((automatic && pending.isEmpty) || manuallyRequested) && saved
        let current = Launch(revision: snapshot.revision, index: selected)
        do {
            guard shouldRun else {
                message = automatic && guest.current == nil ? nil : "Press Resume to preview this edit."
                return
            }
            let previous = prior
            if !manuallyRequested {
                guard let previous, previous.launch.index == current.index else { throw ProjectProgram.Issue.changed }
                // A folder refresh or a return to the editor can reveal a
                // changed input without any change to the active draft.
                if previous.launch == current || previous.inputScan != inputScan {
                    do {
                        try await Task.detached(priority: .utility) { try previous.program.validate() }.value
                    } catch { throw ProjectProgram.Issue.changed }
                    guard !Task.isCancelled, ticket == change, active else { return }
                    if previous.launch == current {
                        prior = Displayed(launch: current, program: previous.program, inputScan: inputScan)
                        message = nil
                        return
                    }
                }
                try await Task.sleep(for: .milliseconds(350))
            }
            try Task.checkCancellation()
            guard change == ticket else { return }
            manual = nil
            building = true
            defer { if ticket == change { building = false } }
            let (result, program) = try await Task.detached(priority: .userInitiated) { [folder, file, path, selected] in
                let program = try ProjectProgram(package: folder, previewing: path, file: file)
                guard program.sources[path]?.elementsEqual(snapshot.text.utf8) == true,
                      manuallyRequested || previous?.program.permitsAutomaticPreview(of: program) == true else {
                    throw ProjectProgram.Issue.changed
                }
                let wasm = try ProjectCompiler.preview(program, index: selected)
                return (wasm, program)
            }.value
            guard !Task.isCancelled, ticket == change, active else { return }
            // The compiler revalidates the saved sources. Check the edit
            // tokens again on the main actor before accepting those inputs.
            let inputs = program.inputPaths.map { folder?.root.appendingPathComponent($0) ?? file.file }
            guard (manuallyRequested || pending.isEmpty), approve(pending, inputs) else {
                throw ProjectProgram.Issue.changed
            }
            guest.start(.init(wasm: result, label: title, projectID: UUID().uuidString, environment: [:]))
            message = nil
            prior = Displayed(launch: current, program: program, inputScan: inputScan)
        } catch is CancellationError {
        } catch ProjectProgram.Issue.changed where !manuallyRequested {
            guard !Task.isCancelled, ticket == change else { return }
            active = false
            message = "Project inputs changed. Review the files and press Resume."
        } catch {
            if !Task.isCancelled, ticket == change { message = error.localizedDescription }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if previews.count > 1 {
                    Picker("Preview", selection: Binding(get: { selected }, set: choose)) {
                        ForEach(previews, id: \.index) { choice in Text(verbatim: choice.label).tag(choice.index) }
                    }
                    .pickerStyle(.menu)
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
                Button(guest.current == nil || !automatic || !active ? "Resume" : "Refresh", action: start)
                    .accessibilityIdentifier("start-swiftui-preview")
                    .disabled(building || previews.isEmpty)
            }.padding(10)
            Divider()
            if !pending.isEmpty {
                let files = pending.paths.prefix(3).map { ($0 as NSString).lastPathComponent }
                Text(verbatim: "Review these files before building\n" + files.joined(separator: ", ")
                     + (pending.paths.count > files.count ? " and \(pending.paths.count - files.count) more" : ""))
                    .font(.callout).lineLimit(3).padding(.horizontal, 10)
            }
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
        .onChange(of: launch, initial: true) { _, value in
            guard let value else { return }
            launch = nil
            if value.revision == draft.revision { choose(value.index) }
        }
        .task(id: change) { await refresh() }
        .onChange(of: phase) { _, phase in
            if phase == .active, active, !building, manual == nil,
               prior?.launch == Launch(revision: draft.revision, index: selected) {
                request = UUID()
            }
        }
        .onDisappear {
            active = false
            manual = nil
            prior = nil
            request = UUID()
            guest.stop()
        }
    }
}
#endif
