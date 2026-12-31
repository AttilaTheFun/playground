#if os(WASI)
import Foundation
import Observation
import ShakerGeometry
import ShakerScene

/// The selected file, undo history and live generation belong to the
/// current viewport. Compiling or rejecting a draft never recreates it.
@MainActor @Observable final class SwiftSession {
    struct Version {
        var text = ""
        var token = ""
        var ground: Float = 0
        var air: Float = 0
        var milliseconds = ""
    }
    @ObservationIgnored var aspect: Float = 1
    @ObservationIgnored private var tracing = false
    @ObservationIgnored private var installed = false
    private struct EditMark: Encodable {
        var token: String
        var tick: Int
        var position: Vector3
        var velocity: Vector3
        var camera: Camera
        var voices: Int
        var airborne: Bool
        var air: Float
    }
    private func trace(_ stage: String, _ token: String, lens: OrbitLens, world: Expedition) {
        let flight = world.state
        let mark = EditMark(token: token, tick: world.tick, position: flight.position,
                            velocity: flight.velocity, camera: lens.shot(flight, aspect: aspect),
                            voices: flight.lit.count, airborne: flight.ground == nil, air: active.air)
        if let data = try? JSONEncoder().encode(mark) {
            _ = platformView?.markEdit(stage: stage, detail: String(decoding: data, as: UTF8.self))
        }
    }
    func submitted(lens: OrbitLens, world: Expedition) {
        if installed {
            installed = false
            trace("frame", active.token, lens: lens, world: world)
        }
    }

    private struct Notice: Decodable { let event: String, token: String, value: String }
    private enum Edit { case apply, undo, redo }
    enum Link { case disconnected, armed, reviewing, watching, editor }

    var visible = false
    var browsing = false
    var selected = FlightRemix.path
    var search = ""
    private(set) var draft = ""
    private(set) var files: [String] = []
    private(set) var active = Version()
    private(set) var status = ""
    private(set) var problem = false
    private(set) var share = ""
    private(set) var link = Link.disconnected
    private(set) var pendingLink: FlightRemix?
    private(set) var canLink = false
    private(set) var canOpenShaker = false
    private var undo: [String] = []
    private var redo: [String] = []
    // The draft belongs to one point in applied history. A successful
    // Apply starts a new branch, but stepping through versions preserves it.
    private var undoneDraft: (depth: Int, text: String)?
    private var draftToRedo: String? { undoneDraft?.depth == undo.count ? undoneDraft?.text : nil }
    private var compiling = ""
    private var fromFile = ""
    private var previous: Version?
    private var operation: Edit = .apply
    @ObservationIgnored private var catalog: [String: String] = [:]
    @ObservationIgnored private var projectSource: String?
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var requesting = false
    @ObservationIgnored private var didCheck = false
    @ObservationIgnored private var editorRevision = ""
    @ObservationIgnored private var firstEditorSource = true

    var busy: Bool { !compiling.isEmpty }
    var editable: Bool { selected == FlightRemix.path && link == .disconnected && !browsing }
    var dirty: Bool { !draft.utf8.elementsEqual(active.text.utf8) }
    var canUndo: Bool { dirty || !undo.isEmpty }
    var canRedo: Bool { !dirty && (draftToRedo != nil || !redo.isEmpty) }
    var canShare: Bool { loaded && (link == .editor || (!dirty && !busy && pendingLink == nil)) }
    var loaded: Bool { !files.isEmpty }
    var live: Bool { !active.token.isEmpty }
    var fileName: String { selected.split(separator: "/").last.map(String.init) ?? "" }
    var text: String {
        guard selected == FlightRemix.path else { return catalog[selected] ?? "" }
        return link == .editor ? active.text : draft
    }
    var filtered: [String] {
        search.isEmpty ? files : files.filter { $0.lowercased().contains(search.lowercased()) }
    }

    func open() {
        visible = true
        guard link != .editor else { return }
        canLink = platformView?.canLinkFile() == true
        canOpenShaker = platformView?.canOpenShaker() == true
        if catalog.isEmpty && !requesting {
            requesting = platformView?.requestSources() == true
            message(requesting ? "Opening the Swift package…" : "Could not load the package.", error: !requesting)
        }
    }

    func close() {
        if link == .armed || link == .reviewing { disconnect() }
        visible = false
        browsing = false
        share = ""
    }

    func decline() {
        pendingLink = nil
        edit(active.text)
        message("Original flight")
        close()
    }

    private func selectAbility() {
        selected = FlightRemix.path
        browsing = false
        search = ""
    }

    func edit(_ text: String) {
        guard link == .disconnected else { return }
        replace(text)
    }

    private func replace(_ text: String, history: Bool = false) {
        guard !draft.utf8.elementsEqual(text.utf8) else { return }
        if !history { undoneDraft = nil }
        operation = .apply
        draft = text
        compiling = ""
        share = ""
        message(dirty ? "Draft · Apply to try it in flight" : runningStatus())
    }

    // Stop discards the Run window. Only changes from its opening source
    // need a reminder, including when Undo brings one back.
    private func runningStatus(_ normal: String = "Running") -> String {
        guard let projectSource, link == .disconnected,
              !active.text.utf8.elementsEqual(projectSource.utf8) else { return normal }
        return "This flight only · Save with Swift ZIP"
    }

    func preset() {
        guard let base = catalog[FlightRemix.path] else { return }
        selectAbility()
        edit(base.replacingOccurrences(of: "return 0", with: "return 4.0 * energy * airborne"))
    }

    private func message(_ text: String, error: Bool = false) {
        status = String(text.prefix(240))
        problem = error
    }

    func apply() {
        guard link != .editor else { return }
        build(.apply)
    }
    func step(back: Bool) {
        guard link == .disconnected, pendingLink == nil else { return }
        selectAbility()
        if dirty {
            guard back else { return }
            // Canceling a history build leaves its entry on the stack.
            // Only an independent draft needs a separate Redo.
            if operation == .apply { undoneDraft = (undo.count, draft) }
            replace(active.text, history: true)
            return
        }
        if !back, let text = draftToRedo {
            undoneDraft = nil
            replace(text, history: true)
            return
        }
        guard let text = back ? undo.last : redo.last else { return }
        replace(text, history: true)
        build(back ? .undo : .redo)
    }

    private func next() -> String { serial += 1; return String(serial) }

    private func buildStatus(_ text: String, error: Bool = false) {
        guard link == .editor else { message(text, error: error); return }
        message(error ? "Previous version · " + text : text, error: error)
        if !editorRevision.isEmpty { _ = platformView?.reportEditor(token: editorRevision, text: status) }
    }

    private func syncEditor() {
        guard !editorRevision.isEmpty else { return }
        // An empty editor message just invalidates a pending build. The
        // editor owns draft errors, including an actually empty file.
        guard !draft.isEmpty else { return }
        guard loaded else {
            buildStatus(requesting ? "Opening the Swift package…" : "Couldn’t load the sources. Reopen the preview.",
                        error: !requesting)
            return
        }
        let initial = firstEditorSource
        firstEditorSource = false
        if initial && active.text.utf8.elementsEqual(draft.utf8) {
            buildStatus("Live · Air 0.0 m/s")
            return
        }
        build(.apply)
    }

    private func build(_ edit: Edit, retrying: Bool = false) {
        operation = edit
        guard loaded, !draft.isEmpty, draft.utf8.count <= FlightRemix.maxSize, !draft.utf8.contains(0) else {
            buildStatus("Use a Swift function up to 8 KB.", error: true)
            return
        }
        let token = (link == .editor ? "ftls-" : "") + next()
        if platformView?.buildFunction(source: draft, name: FlightRemix.symbol, token: token) == true {
            compiling = token
            if !retrying { buildStatus("Compiling Swift…") }
        } else { buildStatus("Compiler unavailable", error: true) }
    }

    private func sample(_ token: String, _ speed: Float, _ gravity: Float,
                        _ energy: Float, _ airborne: Float) -> Float? {
        guard let raw = platformView?.evaluateFunction(token: token, a: Double(speed), b: Double(gravity),
                                                       c: Double(energy), d: Double(airborne)),
              raw.isFinite, (-12...12).contains(raw) else { return nil }
        return Float(raw)
    }

    func impulse(_ speed: Float, _ gravity: Float, _ energy: Float, _ airborne: Float) -> Float {
        // Installing a fallback also cancels a newer candidate in the host.
        var retry = false
        defer { if retry { build(.apply, retrying: true) } }
        while !active.token.isEmpty {
            if let value = sample(active.token, speed, gravity, energy, airborne) { return value }
            if link == .editor && busy { retry = true }
            active = previous ?? Version(text: catalog[FlightRemix.path] ?? "")
            previous = nil
            _ = platformView?.useFunction(token: active.token)
            compiling = ""
            undo.removeAll()
            redo.removeAll()
            undoneDraft = nil
            buildStatus("The live function failed on this jump. Reverted to the last safe version.", error: true)
        }
        return gravityV1(speed, gravity, energy, airborne)
    }

    private func publish(_ notice: Notice, lens: OrbitLens, world: Expedition) {
        guard notice.token == compiling, !compiling.isEmpty else { return }
        compiling = ""
        if tracing { trace("before", notice.token, lens: lens, world: world) }
        guard let ground = sample(notice.token, 5, 9, 1, 0), let air = sample(notice.token, 8, 4, 1, 1),
              platformView?.useFunction(token: notice.token) == true else {
            buildStatus("A test jump failed. Return a number from −12 to 12.", error: true)
            return
        }
        if link != .editor && dirty {
            switch operation {
            case .apply:
                undoneDraft = nil
                redo.removeAll()
                undo.append(active.text)
            case .undo: _ = undo.popLast(); redo.append(active.text)
            case .redo: _ = redo.popLast(); undo.append(active.text)
            }
            if undo.count > 48 { undo.removeFirst() }
        }
        previous = active
        active = Version(text: draft, token: notice.token, ground: ground, air: air, milliseconds: notice.value)
        if tracing {
            trace("installed", notice.token, lens: lens, world: world)
            installed = true
        }
        let label = link == .editor ? "Live · Air \(air) m/s · " : "Live · "
        buildStatus(runningStatus(label + notice.value + " ms"))
        if let remix = pendingLink {
            pendingLink = nil
            close()
            // A remix is the project's starting setup. Use the same path as
            // the live editor so Begin flight and the inspector agree too.
            lens.opening = OrbitOpeningSettings(changes: remix.tuning)
            lens.start(world, guided: false)
        }
    }

    func arm() {
        guard link == .disconnected, !dirty, !busy, pendingLink == nil else { return }
        selectAbility()
        fromFile = next()
        if fileAction("arm") {
            link = .armed
            message("Drop Gravity.swift here or choose the file.")
        }
    }
    func pick() {
        if !fileAction("pick") { message("Drop Gravity.swift here.") }
    }
    func watch() {
        guard link == .reviewing, fileAction("watch") else { return }
        link = .watching
        apply()
    }
    func disconnect() {
        guard link != .editor else { return }
        _ = fileAction("stop")
        if link == .reviewing { draft = active.text }
        fromFile = ""
        link = .disconnected
        compiling = ""
        message("File disconnected")
    }
    private func fileAction(_ action: String) -> Bool {
        platformView?.fileAction(action: action, name: "Gravity.swift", token: fromFile) == true
    }

    func hideShare() { share = ""; message(runningStatus()) }

    private func shareFragment(_ state: Flight) -> String? {
        guard canShare else { return nil }
        return FlightRemix(source: active.text, state: state).fragment()
    }

    func copy(_ state: Flight) {
        guard let hash = shareFragment(state),
              let link = platformView?.copyFragment(fragment: hash), !link.isEmpty else {
            message("Apply this edit before sharing.", error: true)
            return
        }
        message("Copying link…")
    }

    func openInShaker(_ state: Flight) {
        guard canOpenShaker, let hash = shareFragment(state) else {
            message("Apply this edit before opening Shaker.", error: true)
            return
        }
        guard platformView?.openShaker(fragment: hash) == true else {
            message("Couldn’t open Shaker. Try Swift ZIP.", error: true)
            return
        }
        message("Shaker opens in a new tab. Allow pop-ups if blocked.")
    }

    func download(_ state: Flight) {
        guard canShare,
              let data = SourcePackage.archive(catalog, remix: FlightRemix(source: active.text, state: state)),
              platformView?.downloadPackage(value: data.base64EncodedString(), name: "Orbit-Swift.zip") == true
        else {
            message("Apply this edit before exporting.", error: true)
            return
        }
        message(projectSource == nil ? "Open Examples/Package.swift in Shaker or Xcode."
                                     : "In Shaker, choose + → Open Orbit ZIP… to edit this copy.")
    }

    func update(lens: OrbitLens, world: Expedition) {
        guard let host = platformView else { return }
        if !didCheck {
            didCheck = true
            tracing = host.traceEdits()
            let fragment = host.linkFragment()
            if host.isEditorPreview() {
                // The fragment only supplies opening settings. The editor
                // sends saved Swift separately after the user's opt-in.
                link = .editor
                if let shared = FlightRemix.read(fragment) {
                    lens.opening = OrbitOpeningSettings(changes: shared.tuning)
                }
                requesting = host.requestSources()
            } else if fragment.hasPrefix("#take") {
                if lens.stage == .title { lens.replay.receive(fragment) }
            } else if let shared = FlightRemix.read(fragment) {
                pendingLink = shared
                open()
            } else if fragment.hasPrefix("#orbit") || fragment == "#invalid" {
                open()
                message("That remix link is incomplete. Playing the original.", error: true)
            }
        }
        guard visible || requesting || busy || link != .disconnected else { return }
        var editorChanged = false
        for _ in 0..<12 {
            let raw = host.previewEvent()
            guard !raw.isEmpty, let event = try? JSONDecoder().decode(Notice.self, from: Data(raw.utf8)) else { break }
            switch event.event {
            case "editor" where link == .editor:
                // Cancel publication even if this is an empty invalidation
                // or a save with the same bytes as a previous revision.
                compiling = ""
                editorRevision = event.token
                draft = event.value
                share = ""
                editorChanged = true
            case "sources" where requesting:
                requesting = false
                if link == .editor { editorChanged = true }
                guard let values = try? JSONDecoder().decode([String: String].self, from: Data(host.sourceCatalog().utf8)),
                      let original = values[FlightRemix.path] else {
                    message("Couldn't read the source files.", error: true)
                    continue
                }
                catalog = values
                files = values.keys.filter { $0.hasSuffix(".swift") }.sorted()
                active = Version(text: original)
                if link == .editor { continue }
                draft = pendingLink?.source ?? original
                if host.isProjectRun() { projectSource = draft }
                if !problem { message(pendingLink == nil ? "Return a boost in m/s, from −12 to 12." : "Review this remix before running its Swift.") }
            case "unavailable" where requesting:
                requesting = false
                if link == .editor { editorChanged = true; continue }
                message("No connection. Reopen Swift to try again.", error: true)
            case "built": publish(event, lens: lens, world: world)
            case "error" where !compiling.isEmpty && event.token == compiling:
                compiling = ""
                buildStatus(event.value.replacingOccurrences(of: "Input.swift:", with: "Gravity.swift:"), error: true)
                if tracing { trace("rejected", event.token, lens: lens, world: world) }
            case "copied": message("Link copied · Includes Gravity.swift and settings")
            case "manual": share = event.value; message("Select and copy this link.")
            case "offer" where event.token == fromFile && link == .armed:
                link = .reviewing
                replace(event.value)
                message("Watch runs each saved change. Shaker only reads this file.")
            case "change" where event.token == fromFile && link == .watching:
                replace(event.value)
                apply()
            case "fileError" where link != .editor && event.token == fromFile:
                disconnect()
                message(event.value, error: true)
            default: break
            }
        }
        if editorChanged { syncEditor() }
    }
}
#endif
