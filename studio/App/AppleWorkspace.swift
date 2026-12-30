#if os(iOS) || os(macOS)
import Foundation
import ShakerDocument
import ShakerScene
import ShakerGeometry
import ShakerExamples
import SwiftUI

extension Session {
    func leaveWorkspace() {
        playing = false
        endNavigation()
        cancelBuild()
        attempt { try saveIfNeeded() }
    }
}

private enum Panel: String, Identifiable {
    case open = "Open Scene", library = "Library", export = "Export", source = "Swift"
    var id: Self { self }
}

struct AppleWorkspace: View {
    @Bindable var session: Session
    @Environment(\.scenePhase) private var phase
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.horizontalSizeClass) private var horizontal
    @State private var inspectorVisible = false
    #else
    @State private var inspectorVisible = true
    #endif
    @State private var deferredPresentation: (() -> Void)?
    @State private var requestedExport: (() -> Void)?
    @State private var panel: Panel?
    private enum InspectorTab { case objects, details, material }
    @State private var tab = InspectorTab.details
    #if os(macOS)
    @FocusState private var editingSwift: Bool
    #endif

    var body: some View {
        layout
            .navigationTitle(session.scene.name)
            .toolbar { tools }
            .sheet(item: $panel, onDismiss: {
                let export = requestedExport
                requestedExport = nil
                export?()
            }) { item in
                NavigationStack {
                    sheet(item)
                        .navigationTitle(item.rawValue)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close") { panel = nil }
                            }
                        }
                }
                #if os(macOS)
                .frame(minWidth: 480, idealWidth: 540, minHeight: 380, idealHeight: 510)
                #endif
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .modifier(PhoneFiles(session: session))
            #else
            .focusedSceneValue(\.studioCommands, StudioActions(
                open: open, save: { session.save() }, export: { panel = .export },
                inspector: { inspectorVisible.toggle() }, library: { showLibrary() },
                undo: { session.undo() }, redo: { session.undo(true) },
                canUndo: session.editor.canUndo, canRedo: session.editor.canRedo, editingSwift: editingSwift))
            #endif
            .onChange(of: phase) {
                if phase != .active {
                    session.endNavigation()
                    session.playing = false
                }
                if phase == .background { session.attempt { try session.saveIfNeeded() } }
            }
    }

    @ViewBuilder private var layout: some View {
        #if os(iOS)
        if vertical == .compact {
            HStack(spacing: 0) {
                canvas
                if inspectorVisible {
                    Divider()
                    inspector.frame(width: 286)
                }
            }
        } else if horizontal == .compact {
            GeometryReader { size in
                let height = min(380, size.size.height * 0.50)
                canvas
                    .padding(.bottom, inspectorVisible ? height : 0)
                    .sheet(isPresented: $inspectorVisible, onDismiss: {
                        let present = deferredPresentation
                        deferredPresentation = nil
                        present?()
                    }) {
                        inspector
                            .padding(.top, 15)
                            .presentationDetents([.height(height), .large])
                            .presentationDragIndicator(.visible)
                            .presentationBackgroundInteraction(.enabled(upThrough: .height(height)))
                    }
            }
        } else {
            regular
        }
        #else
        regular
        #endif
    }

    private var regular: some View {
        canvas.inspector(isPresented: $inspectorVisible) {
            inspector.inspectorColumnWidth(min: 265, ideal: 315, max: 440)
        }
    }

    private var tabPicker: some View {
        Picker("Panel", selection: $tab) {
            Text("Objects").tag(InspectorTab.objects)
            Text("Details").tag(InspectorTab.details)
            if session.node?.geometry != nil { Text("Material").tag(InspectorTab.material) }
        }
        .labelsHidden()
        .onChange(of: session.node?.geometry != nil) {
            if session.node?.geometry == nil && tab == .material { tab = .details }
        }
    }

    private var inspector: some View {
        VStack(spacing: 0) {
            HStack {
                #if os(macOS)
                tabPicker.pickerStyle(.segmented).frame(maxWidth: .infinity)
                #else
                ViewThatFits(in: .horizontal) {
                    tabPicker.pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false)
                    tabPicker.pickerStyle(.menu).lineLimit(1)
                }
                if horizontal == .compact && vertical != .compact {
                    Spacer(minLength: 0)
                    Button("Done") { inspectorVisible = false }.frame(minWidth: 44, minHeight: 44)
                }
                #endif
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.horizontal).padding(.vertical, 6)
            Divider()
            if tab == .objects {
                ObjectList(session: session) { tab = .details }
            } else {
                PropertyForm(session: session, editingMaterial: tab == .material) {
                    presentAfterInspector { session.importLighting() }
                }
                .id(tab)
            }
        }
    }

    private var canvas: some View {
        VStack(spacing: 0) {
            Viewport(session: session, showHandles: panel == nil)
                .background(Color.black, ignoresSafeAreaEdges: [])
            #if os(macOS)
            if session.showingCode {
                Divider()
                source.focused($editingSwift).frame(minHeight: 130, idealHeight: 220, maxHeight: 260)
            }
            #endif
            if session.hasTimeline {
                PlaybackBar(session: session)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            if session.exporting {
                HStack {
                    if let percent = session.exportPercent { ProgressView(value: Double(percent), total: 100) }
                    else { ProgressView() }
                    Button("Cancel") { session.exportTask?.cancel() }
                }.padding(.horizontal)
            }
            if !session.failure.isEmpty {
                Label(session.failure, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout).padding(6)
            } else {
                status
            }
        }
    }

    @ViewBuilder private var status: some View {
        #if os(macOS)
        Divider()
        HStack {
            Text(session.status.isEmpty ? (session.usesHardware ? "Metal" : "CPU preview") : session.status)
                .lineLimit(1)
            Spacer()
            Text("\(session.frame.objects.count) meshes  ·  \(session.triangleCount) triangles")
        }.font(.caption).foregroundStyle(.secondary).padding(.horizontal).padding(.vertical, 6)
        #else
        if !session.status.isEmpty && vertical != .compact {
            Text(session.status).font(.caption).foregroundStyle(.secondary).lineLimit(2).padding(5)
        }
        #endif
    }

    // A partially open phone inspector leaves the toolbar interactive.
    // Wait for the sheet to finish dismissing before presenting the next one.
    private func presentAfterInspector(_ action: @escaping () -> Void) {
        #if os(iOS)
        if horizontal == .compact && vertical != .compact && inspectorVisible {
            deferredPresentation = action
            inspectorVisible = false
            return
        }
        #endif
        action()
    }

    private func export(_ format: Format, animated: Bool = false, trace: Bool = false) {
        requestedExport = { session.export(format, animated: animated, trace: trace) }
        panel = nil
    }

    private func open() {
        session.playing = false
        session.reloadList()
        presentAfterInspector { panel = .open }
    }

    private func showLibrary() {
        session.playing = false
        presentAfterInspector { panel = .library }
    }

    private func inspect(_ hierarchy: Bool) {
        tab = hierarchy ? .objects : .details
        inspectorVisible = true
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            #if os(macOS)
            Button("Open Scene", systemImage: "folder", action: open).help("Open Scene")
            Button("Save Version", systemImage: "square.and.arrow.down") { session.save() }
                .help("Save a local version")
            Button("Undo", systemImage: "arrow.uturn.backward") { session.undo() }
                .disabled(!session.editor.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { session.undo(true) }
                .disabled(!session.editor.canRedo)
            #else
            Button("Undo", systemImage: "arrow.uturn.backward") { session.undo() }
                .disabled(!session.editor.canUndo)
            #endif
            add
            Menu {
                Button("Open Scene…", systemImage: "folder", action: open)
                Button("Save Version", systemImage: "square.and.arrow.down") { session.save() }
                Button("Import Project, GLB or STL…", systemImage: "square.and.arrow.down.on.square") { presentAfterInspector { session.importScene() } }
                Button("Export…", systemImage: "square.and.arrow.up") { presentAfterInspector { panel = .export } }.disabled(session.exporting)
                Divider()
                Button("Undo", systemImage: "arrow.uturn.backward") { session.undo() }
                    .disabled(!session.editor.canUndo)
                Button("Redo", systemImage: "arrow.uturn.forward") { session.undo(true) }
                    .disabled(!session.editor.canRedo)
                Divider()
                Button("Objects", systemImage: "list.bullet.indent") { inspect(true) }
                Button("Swift Source", systemImage: "chevron.left.forwardslash.chevron.right") {
                    #if os(macOS)
                    session.showingCode.toggle()
                    #else
                    presentAfterInspector { panel = .source }
                    #endif
                }
                if session.editor.document.animation == nil {
                    Button("Create Clip", systemImage: "film") { session.newAnimation() }
                }
            } label: { Label("Scene Actions", systemImage: "ellipsis.circle") }
            .accessibilityIdentifier("scene-actions")
            Button("Inspector", systemImage: "sidebar.right") {
                inspectorVisible.toggle()
            }.accessibilityIdentifier("studio-inspector").help("Show or hide inspector")
        }
    }

    private var add: some View {
        Menu {
            Button("Library…", systemImage: "books.vertical", action: showLibrary)
            Divider()
            Button("Box", systemImage: "cube") { session.add(.box(size: [0.24, 0.24, 0.24], bevel: 0.014), name: "Box") }
            Button("Orb", systemImage: "circle") { session.add(.sphere(radius: 0.13), name: "Orb") }
            Button("Vase", systemImage: "cylinder") { session.add(.vase(Vase()), name: "Vase") }
        } label: { Label("Add Object", systemImage: "plus") }
    }

    @ViewBuilder private var source: some View {
        ProjectSources(session: session)
    }

    @ViewBuilder private func sheet(_ item: Panel) -> some View {
        switch item {
        case .open:
            List {
                Section("Play") {
                    Button("Snowshift", systemImage: "figure.snowboarding") {
                        session.showSnowshift()
                        if session.showingSnowshift { panel = nil }
                    }
                }
                Section("Scenes") {
                    ForEach(ScenePreset.allCases, id: \.self) { preset in
                        if preset != .swift || session.canCompileScene {
                            Button(preset.rawValue) {
                                preset.open(in: session)
                                if session.failure.isEmpty { panel = nil }
                            }
                        }
                    }
                }
                Section("Saved Versions") {
                    if session.versions.isEmpty { Text("Choose Save Version to keep a copy here.").foregroundStyle(.secondary) }
                    ForEach(session.versions, id: \.self) { name in
                        Button {
                            session.open(name)
                            if session.failure.isEmpty { panel = nil }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(session.versionTitles[name] ?? "Scene")
                                Text(savedAt(name)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !session.failure.isEmpty { Text(session.failure).foregroundStyle(.red) }
            }
        case .library: AssetBrowser(session: session, shown: Binding(get: { panel == .library }, set: { if !$0 { panel = nil } }))
        case .export: exportForm
        case .source: source
        }
    }

    private var exportForm: some View {
        Form {
            Section("Project and model") {
                Button("Editable Shaker Project") { export(.shaker) }
                Button("Current Pose (.glb)") { export(.glb) }
                if session.canShoot || session.editor.document.animation != nil {
                    Button("Animated Scene (.glb)") { export(.glb, animated: true) }
                }
            }
            Section {
                Picker("Framing", selection: $session.framing) {
                    ForEach(ShakerDocument.Presentation.Framing.allCases, id: \.self) { frame in
                        Text(frame.label).tag(frame)
                    }
                }
                Picker("Tap", selection: $session.tap) {
                    Text("Play or pause").tag(ShakerDocument.Presentation.Tap.play)
                    Text("Focus object").tag(ShakerDocument.Presentation.Tap.focus)
                    Text("Reset camera").tag(ShakerDocument.Presentation.Tap.reset)
                }
                Toggle("Tap sound", isOn: $session.sound)
                Button("Export Interactive Website…") { export(.zip) }
            } header: {
                Text("Interactive website")
            } footer: {
                Text("The ZIP includes a viewer, scene data and animation. Swift files stay private. Nothing is uploaded.")
            }
            if session.hasTimeline {
                Section("Movie") {
                    Button(session.framing == .portrait ? "Export MP4 (540 × 960)" : "Export MP4 (960 × 540)") {
                        export(.mp4)
                    }
                    Text("H.264 · 30 fps · silent · up to 60 seconds").font(.caption)
                }
            }
            Section("Image") {
                Button(session.framing == .portrait ? "Render PNG (540 × 960)" : "Render PNG (960 × 540)") { export(.png) }
            }
            Section("Path Tracing") {
                Picker("Short side", selection: $session.traceHeight) {
                    ForEach([270, 540, 1080], id: \.self) { value in Text("\(value) px").tag(value) }
                }
                Picker("Samples", selection: $session.traceSamples) {
                    ForEach([4, 8, 32, 64], id: \.self) { value in Text("\(value)").tag(value) }
                }
                Picker("Bounces", selection: $session.traceBounces) {
                    ForEach([1, 2, 4], id: \.self) { value in Text("\(value)").tag(value) }
                }
                Button("Path Trace PNG") { export(.png, trace: true) }
            }
        }.formStyle(.grouped)
    }
}
#endif
