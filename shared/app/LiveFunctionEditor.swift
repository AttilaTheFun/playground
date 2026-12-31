#if canImport(ShakerMCP) && (os(macOS) || os(Linux))
import Foundation
import Observation
import ShakerMCP
import ShakerWorkspace

/// Supplied by the linked product, never by a project manifest. A draft is
/// compiled separately and exercised on real arguments before it can run.
struct LiveFunctionSpec: Sendable {
    let name: String
    let range: ClosedRange<Float>
    let samples: [SIMD4<Float>]
}

/// A running worker tells us which samples to show. Only the selected
/// source tells us whether those samples match the current draft.
struct LiveFunctionStatus {
    enum State: String {
        case compiling = "Compiling…"
        case builtIn = "Built-in version"
        case previous = "Previous version"
        case running = "Running"
        case live = "Live"
    }
    enum Action { case openSource, apply }
    let state: State
    let action: Action?

    init(installed: String?, selected: String?, retained: String?, compiling: Bool,
         failed: Bool, automatic: Bool) {
        if compiling { state = .compiling }
        else if let installed {
            if failed { state = .previous }
            else if let selected { state = selected == installed ? .live : .previous }
            else if let retained, retained != installed { state = .previous }
            else { state = .running }
        } else { state = .builtIn }

        if selected == nil { action = .openSource }
        else if !automatic || failed { action = .apply }
        else { action = nil }
    }
}

private actor LiveCompiler {
    let executable: URL
    let spec: LiveFunctionSpec
    private var spare: LiveFunction?

    init(executable: URL, spec: LiveFunctionSpec) {
        self.executable = executable
        self.spec = spec
    }

    func prepare(_ source: String) throws -> (LiveFunction, [Float], Double) {
        try Task.checkCancellation()
        let worker = try spare ?? LiveFunction(executable: executable)
        spare = nil
        let compileMS = try worker.compile(name: spec.name, source: source)
        let values = try spec.samples.map {
            try worker.call($0, within: spec.range, before: .now() + .seconds(1))
        }
        return (worker, values, compileMS)
    }

    func recycle(_ worker: LiveFunction) { spare = worker }
}

@MainActor @Observable final class LiveFunctionEditor {
    @MainActor private final class Activity {
        var calls = 0
        var lastValue: Float?

        func clear() {
            calls = 0
            lastValue = nil
        }
    }

    private struct Version {
        let worker: LiveFunction
        let revision: String
        let source: String
        let samples: [Float]
        let compileMS: Double
        let prepareMS: Double
    }

    @ObservationIgnored private let compiler: LiveCompiler
    @ObservationIgnored private let spec: LiveFunctionSpec
    @ObservationIgnored private var ticket = UUID()
    @ObservationIgnored private var previous: Version?
    @ObservationIgnored private weak var activity: Activity?
    @ObservationIgnored private var evaluatedRevision: String?
    @ObservationIgnored private var retained: (url: URL, base: Data, draft: SourceDraft, installed: String?)?
    private var installed: Version?
    private(set) var compiling = false
    private(set) var diagnostic = ""
    var revision: String? { installed?.revision }
    var samples: [Float] { installed?.samples ?? [] }

    init(executable: URL, spec: LiveFunctionSpec) {
        self.spec = spec
        compiler = LiveCompiler(executable: executable, spec: spec)
    }

    // Only the visible preview attachment holds these counters. A new grant,
    // document or generation always starts empty, even if play continues.
    func reader() -> DesktopEditorEndpoint.LiveReader {
        let activity = Activity()
        self.activity = activity
        return { [weak self] revision in
            guard let self, self.activity === activity else { return nil }
            return self.report(for: revision)
        }
    }

    func report(for revision: String) -> DesktopEditorEndpoint.LiveStatus {
        .init(name: spec.name, installed: installed?.revision, samples: samples,
              diagnostic: revision == evaluatedRevision && !diagnostic.isEmpty ? diagnostic : nil,
              compileMS: installed?.compileMS, prepareMS: installed?.prepareMS,
              calls: activity?.calls, lastValue: activity?.lastValue)
    }

    func status(selected: String?, automatic: Bool) -> LiveFunctionStatus {
        // A later installation supersedes the retained pending change.
        let known = retained?.installed == revision ? retained?.draft.revision : nil
        return LiveFunctionStatus(installed: revision, selected: selected, retained: known,
                                  compiling: compiling, failed: !diagnostic.isEmpty, automatic: automatic)
    }

    // The package picker stores the draft bytes. Retain its Undo history
    // only while both the base file and draft still match byte for byte.
    func retain(_ file: ProjectFile, draft: SourceDraft) {
        retained = (file.file, file.original, draft, revision)
        retained?.draft.endTyping()
    }

    // Explicit Run from another file uses the saved source. Keep its
    // revision for the next visit, including when Gravity was never open.
    func stagedDraft(_ saved: Data, at url: URL) -> SourceDraft {
        if let retained, retained.url.path.utf8.elementsEqual(url.path.utf8),
           saved == retained.base, saved.elementsEqual(retained.draft.text.utf8) {
            return retained.draft
        }
        let draft = SourceDraft(String(decoding: saved, as: UTF8.self))
        retained = (url, saved, draft, revision)
        return draft
    }

    func restore(_ file: ProjectFile) -> SourceDraft? {
        guard let retained, retained.url.path.utf8.elementsEqual(file.file.path.utf8) else { return nil }
        self.retained = nil
        guard file.original == retained.base, file.draft.elementsEqual(retained.draft.text.utf8) else { return nil }
        return retained.draft
    }

    // An existing installation can survive a failed update. Only a successful
    // update of the requested draft can authorize a new Run window.
    enum Update: Equatable {
        case installed
        case rejected(String)
        case superseded
    }

    @discardableResult
    func update(_ draft: SourceDraft, current: () -> Bool) async -> Update {
        guard !Task.isCancelled, current() else { return .superseded }
        // Restoring an unchanged draft after browsing another file must
        // preserve the running worker. Failed requests can be retried.
        let request = UUID()
        ticket = request
        if installed?.revision == draft.revision && diagnostic.isEmpty {
            compiling = false
            return .installed
        }
        compiling = true
        defer { if request == ticket { compiling = false } }
        do {
            let start = ProcessInfo.processInfo.systemUptime
            let (worker, samples, compileMS) = try await compiler.prepare(draft.text)
            guard request == ticket, !Task.isCancelled, current() else { return .superseded }
            // Undo or a new attachment can give identical code a new revision.
            // Another copy of the same function would fail on the same jump.
            let repeated = installed?.source.utf8.elementsEqual(draft.text.utf8) == true
            let spare = repeated ? installed?.worker : previous?.worker
            if let spare { Task { await compiler.recycle(spare) } }
            if !repeated { previous = installed }
            activity?.clear()
            installed = Version(worker: worker, revision: draft.revision, source: draft.text,
                                samples: samples, compileMS: compileMS,
                                prepareMS: (ProcessInfo.processInfo.systemUptime - start) * 1000)
            evaluatedRevision = draft.revision
            diagnostic = ""
            return .installed
        } catch {
            guard request == ticket, !Task.isCancelled, current() else { return .superseded }
            evaluatedRevision = draft.revision
            diagnostic = String(describing: error)
            return .rejected(diagnostic)
        }
    }

    /// Only an input edge calls the worker. Compilation and validation run
    /// elsewhere. Both the new and fallback function share the same deadline.
    func evaluate(_ input: SIMD4<Float>) -> Float {
        guard let installed else { return 0 }
        let deadline = DispatchTime.now() + .milliseconds(6)
        let result: Float
        do {
            result = try installed.worker.call(input, within: spec.range, before: deadline)
        } catch {
            evaluatedRevision = installed.revision
            diagnostic = String(describing: error)
            self.installed = previous
            previous = nil
            activity?.clear()
            guard let fallback = self.installed, DispatchTime.now() < deadline,
                  let value = try? fallback.worker.call(input, within: spec.range, before: deadline) else { return 0 }
            result = value
        }
        activity?.calls += 1
        activity?.lastValue = result
        return result
    }
}
#endif
