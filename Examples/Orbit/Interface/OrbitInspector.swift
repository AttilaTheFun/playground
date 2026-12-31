#if os(macOS) || os(iOS)
import Foundation
import ShakerWorld
import SwiftUI
import UniformTypeIdentifiers

private struct SettingsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.swiftSource] }
    let bytes: Data

    init(_ bytes: Data) { self.bytes = bytes }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.bytes = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

/// A native inspector for an embedded game. The same editor as the in-game
/// panel coalesces slider drags and records each change in the input stream.
@MainActor public struct OrbitInspector: View {
    private let session: OrbitSession
    @State private var document: SettingsDocument?
    @State private var exporting = false
    @State private var saveIssue: String?

    public init(session: OrbitSession) { self.session = session }

    private var lens: OrbitLens { session.lens }
    private var editor: FlightEditor { lens.editor }
    private var world: Expedition { session.world }
    private var editable: Bool {
        !lens.watching && (lens.stage == .exploring || lens.stage == .paused) && lens.error == nil
    }

    public var body: some View {
        Form {
            Section("Flight") {
                HStack {
                    Text(lens.status.isEmpty ? "Meadow" : lens.status.capitalized)
                    Spacer()
                    Text(lens.notes).monospacedDigit().foregroundStyle(.secondary)
                }
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    LabeledContent("Speed", value: String(format: "%.1f m/s", Double(world.state.speed)))
                        .monospacedDigit()
                }
                flightActions
            }
            Section("Planet") {
                Picker("Planet", selection: Binding(get: { editor.planet }, set: {
                    editor.end()
                    editor.planet = $0
                })) {
                    ForEach(PlanetID.allCases, id: \.self) { id in
                        Text(String(describing: id).capitalized).tag(id)
                    }
                }
                Toggle("Focus on planet", isOn: Binding(
                    get: { editor.focused }, set: { editor.focused = $0 }
                )).disabled(!editable || lens.stage != .exploring)
                parameter(.gravity, "Gravity", "m/s²")
                parameter(.spin, "Spin", "rad/s")
                if editor.planet != .eclipse {
                    parameter(.orbitPeriod, "Orbit period", "s")
                    parameter(.orbitRadius, "Orbit radius", "m")
                }
            }
            Section("Traveler") {
                parameter(.walkSpeed, "Run speed", "m/s")
                parameter(.jumpSpeed, "Jump speed", "m/s")
                parameter(.steering, "Steering", "m/s²")
                parameter(.toolPower, "Field power", "m/s²")
            }
            Section {
                HStack {
                    Text("Adjustments")
                    Spacer()
                    Button { editor.applyHistory(back: true) } label: {
                        Label("Undo Adjustment", systemImage: "arrow.uturn.backward")
                    }.help("Undo Adjustment").disabled(!editor.canUndo)
                    Button { editor.applyHistory(back: false) } label: {
                        Label("Redo Adjustment", systemImage: "arrow.uturn.forward")
                    }.help("Redo Adjustment").disabled(!editor.canRedo)
                }.labelStyle(.iconOnly).controlSize(.small).disabled(!editable)
                Text(tuningHelp).font(.caption).foregroundStyle(.secondary)
                if editable {
                    Button("Save Initial Settings…", systemImage: "square.and.arrow.down") {
                        guard editable, !exporting else { return }
                        do {
                            document = SettingsDocument(try editor.openingSettings(for: world.state))
                            exporting = true
                        } catch { saveIssue = error.localizedDescription }
                    }
                    .accessibilityIdentifier("save-orbit-settings")
                    Text("Use OpeningSettings.swift in a fresh copy’s Orbit/Abilities folder. It sets only the starting values for a new flight.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .fileExporter(isPresented: $exporting, document: document, contentType: .swiftSource,
                      defaultFilename: "OpeningSettings.swift") { result in
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                saveIssue = error.localizedDescription
            }
        }
        .alert("Save Initial Settings", isPresented: Binding(
            get: { saveIssue != nil }, set: { if !$0 { saveIssue = nil } }
        )) { Button("OK") { saveIssue = nil } } message: {
            Text(verbatim: saveIssue ?? "")
        }
        .onAppear {
            lens.hasInspector = true
            editor.visible = false
            synchronize()
        }
        .onChange(of: lens.stage) { _, _ in synchronize() }
        .onChange(of: lens.opening) { _, _ in
            if lens.stage == .title { synchronize() }
        }
        .onDisappear {
            editor.end()
            editor.focused = false
            lens.hasInspector = false
        }
    }

    private func synchronize() {
        var state = world.state
        if lens.stage == .title && world.tick == 0 {
            // Show the starting values without advancing the recording.
            for change in lens.openingSettings { state.apply(change) }
        }
        editor.synchronize(state)
    }

    @ViewBuilder private var flightActions: some View {
        switch lens.stage {
        case .title:
            Button(lens.resumeName.isEmpty ? "Begin Flight" : "Continue") { lens.confirm(world) }
                .disabled(lens.showingFlights)
        case .exploring, .paused:
            HStack {
                Button(lens.stage == .paused ? "Resume" : "Pause") {
                    lens.transition(lens.stage == .paused ? .exploring : .paused)
                }
                if lens.watching {
                    Button("Take Over") {
                        lens.controls.releaseAll()
                        lens.watching = false
                        editor.synchronize(world.state)
                    }
                }
            }
        case .theater:
            Button("Leave Theater") { lens.closeTheater(world, resumeHere: false) }
                .disabled(lens.film.exporting)
        case .complete:
            Button("Explore") { lens.transition(.exploring) }
        }
    }

    private var tuningHelp: String {
        if lens.stage == .title && !lens.openingSettings.isEmpty {
            return lens.resumeName.isEmpty
                ? "Begin flight uses the imported inspector settings."
                : "Choose Flights → Begin flight to use the imported settings. Continue restores the saved flight."
        }
        if lens.stage == .theater { return "Playback uses the flight’s recorded settings." }
        if lens.watching { return "Take over the flight to change its settings." }
        if !editable { return "Start a flight to adjust the planets and traveler." }
        if lens.stage == .paused { return "Changes take effect when you resume." }
        return "Changes are recorded with this flight."
    }

    private func parameter(_ key: FlightTuning.Property, _ name: String, _ unit: String) -> some View {
        let limits = key.range
        let value = String(format: key == .spin ? "%.3f" : "%.2f", Double(editor.read(key))) + " " + unit
        return VStack(alignment: .leading, spacing: 3) {
            LabeledContent(name, value: value).monospacedDigit()
            Slider(value: Binding(get: { Double(editor.read(key)) }, set: {
                if editable { editor.adjust(key, value: Float($0)) }
            }), in: Double(limits.lowerBound)...Double(limits.upperBound),
            step: key == .spin ? 0.001 : 0.01, onEditingChanged: { active in
                if active { editor.begin(key) } else { editor.end() }
            })
            .accessibilityLabel(name)
            .accessibilityValue(value)
        }.disabled(!editable)
    }
}
#endif
