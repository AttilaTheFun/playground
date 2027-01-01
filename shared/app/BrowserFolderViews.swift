#if os(WASI) || os(Android)
import Foundation
import ShakerMedia
import SwiftUI

struct BrowserProjectMenu: View {
    let create: () -> Void
    let restoreExamples: () -> Void
    let opened: (BrowserFolder, String) throws -> Void
    @State private var importing = false
    @State private var failure: String?

    var body: some View {
        Menu {
            #if os(WASI)
            Button("Open…", systemImage: "folder") { choose() }
            #endif
            Button("New Project…", systemImage: "doc.badge.plus", action: create)
            Button("Open Swift ZIP…", systemImage: "doc.zipper") { choose(archive: true) }
            Button("Open Examples", systemImage: "folder", action: restoreExamples)
        } label: {
            Label("Project Options", systemImage: "plus")
        }
        .accessibilityIdentifier("project-options")
        .help("Open or create a Swift project")
        .disabled(importing)
        .alert("Couldn’t open the project", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) { Button("OK") { failure = nil } } message: {
            Text(failure ?? "")
        }
    }

    private func choose(archive: Bool = false) {
        guard !importing else { return }
        #if os(Android)
        guard let picker = BrowserProjectHost.service else {
            failure = "The document picker is unavailable."
            return
        }
        #else
        // Start synchronously while the browser counts this gesture.
        guard let picker = BrowserProjectHost.service, archive ? picker.chooseZIP() : picker.choose() else {
            failure = archive ? "This browser couldn’t open the file picker. Try again."
                : "This browser couldn’t open a folder picker. Try Open again in a browser that supports folder selection."
            return
        }
        #endif
        importing = true
        Task { @MainActor in
            defer { importing = false }
            do {
                if let (folder, name) = try await BrowserProjectHost.collect(picker, archive: archive) {
                    try opened(folder, name)
                }
            } catch {
                failure = (error as? LocalizedError)?.errorDescription
                    ?? "Check the selected files and available storage, then try again."
            }
        }
    }
}

struct BrowserFolderPage: View {
    private struct Preview {
        let id = UUID()
        let path: String
        let program: BrowserProgram
        var stale = false
    }

    let folder: BrowserFolder
    let active: () -> Bool
    let reveal: () -> Void
    @State private var creatingMedia = false
    @State private var mediaInput = PendingEditorInput()
    @State private var createdPath: String?
    @State private var searching = false
    @State private var showingFiles = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var phase
    @State private var request: UUID?
    @State private var running = false
    @State private var diagnostics: String?
    @State private var exportError: String?
    @State private var omissionError: String?
    @State private var exporting = false
    @State private var confirmReload = false
    @State private var retry: (action: BrowserProgram.Action, onWeb: Bool)?
    @State private var webRun: URL?
    @State private var preview: Preview?
    @State private var terminal: String?
    @State private var builtLibrary: (name: String, archive: Data)?

    var body: some View {
        let slot = folder.selected
        VStack(alignment: .leading, spacing: 10) {
            actions
            if let builtLibrary {
                HStack {
                    Text("Built \(folder.product) for WASI").font(.footnote)
                    Spacer()
                    Button("Download Library") {
                        BrowserProjectHost.service?.downloadZIP(name: builtLibrary.name + ".zip",
                                                                base64: builtLibrary.archive.base64EncodedString())
                    }
                }
            }
            BrowserPreviewLayout(title: Binding(get: {
                guard let preview else { return nil }
                return preview.stale ? "Last successful preview" : preview.program.previewName
            }, set: { if $0 == nil { preview = nil } }), content: editor(slot))
            if preview != nil, let diagnostics {
                // A modal presentation replaces the browser's root view.
                // Keep an active guest mounted through a failed refresh.
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Build failed").font(.headline)
                        Spacer()
                        Button("Done") { self.diagnostics = nil }
                    }
                    ScrollView {
                        Text(verbatim: diagnostics)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 120)
                }
                .accessibilityIdentifier("preview-diagnostics")
            }
            if folder.inspecting == nil { contentError }
            if let error = folder.error {
                if sizeClass == .compact {
                    Text(error).font(.footnote)
                    recoveryActions.buttonStyle(.bordered)
                } else {
                    HStack {
                        Text(error).font(.footnote)
                        recoveryActions
                    }
                }
            }
        }
        .padding()
        .onAppear {
            if folder.text == nil { Task { @MainActor in await folder.select(slot) } }
        }
        .alert("Discard your changes and reload?", isPresented: $confirmReload) {
            Button("Reload Saved File", role: .destructive) {
                Task { @MainActor in await folder.select(slot, discardDraft: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Reload replaces the text in this editor with the file saved in this project.")
        }
        .alert("Couldn’t save the package", isPresented: Binding(
            get: { exportError != nil }, set: { if !$0 { exportError = nil } }
        )) { Button("OK") { exportError = nil } } message: {
            Text(exportError ?? "")
        }
        .onDisappear { cancel() }
        .sheet(isPresented: $creatingMedia, onDismiss: openCreatedMedia) {
            NewMediaPanel(project: folder.id, showsSource: folder.content?.configuration.allowsSource == true,
                          list: { folder.mediaLocations },
                          options: { try folder.mediaOptions(at: $0) },
                          path: { try folder.mediaPath(named: $0, at: $1) },
                          create: { name, source, location in
                              createdPath = try await folder.createMedia(named: name, source: source, at: location)
                              creatingMedia = false
                          }, cancel: { creatingMedia = false })
        }
        .sheet(isPresented: $searching) {
            BrowserQuickOpen(folder: folder) { searching = false }
        }
        .sheet(isPresented: $showingFiles) {
            BrowserProjectFiles(folder: folder) { showingFiles = false }
        }
        .onChange(of: folder.revision) { _ in
            if preview?.path == folder.path {
                invalidateBuild()
                preview?.stale = true
            } else {
                cancel()
            }
            closeTerminal()
        }
        .onChange(of: phase) { phase in
            // A different tab may have edited a shared module or resource.
            guard phase == .active, let previous = preview, !previous.stale else { return }
            Task { @MainActor in
                do { try await previous.program.validate(in: folder) }
                catch { if preview?.id == previous.id { preview?.stale = true } }
            }
        }
        .browserBuildError(Binding(
            get: { preview == nil ? diagnostics : nil },
            set: { diagnostics = $0 }
        )) {
            if let retry { run(retry.action, onWeb: retry.onWeb) }
        }
        #if os(Android)
        .sheet(isPresented: Binding(get: { webRun != nil }, set: { if !$0 { webRun = nil } })) {
            WebRunSheet(url: webRun, title: folder.product)
        }
        #endif
        .fullScreenCoverOrSheet(isPresented: Binding(
            get: { folder.inspecting != nil },
            set: { if !$0, !folder.mediaBusy, mediaInput.canLeave() { folder.inspecting = nil } }
        )) {
            inspector
                .interactiveDismissDisabled(mediaInput.pending || folder.mediaBusy)
        }
        .fullScreenCoverOrSheet(isPresented: Binding(
            get: { terminal != nil }, set: { if !$0 { closeTerminal() } }
        )) {
            if let terminal {
                BrowserTerminal(id: terminal, title: folder.product, close: closeTerminal)
                    .id(terminal)
            }
        }
        .runCover(isPresented: $running, title: folder.product.isEmpty ? "Running App" : folder.product)
    }

    private func openCreatedMedia() {
        guard let path = createdPath, let slot = folder.paths.firstIndex(of: path) else { return }
        createdPath = nil
        Task { @MainActor in
            guard active(), await folder.select(slot, waitForIndex: true), active(),
                  let entry = folder.content?.entries(in: path).first else { return }
            await folder.inspect(entry)
        }
    }

    private var recoveryActions: some View {
        HStack(spacing: 16) {
            if folder.text != nil && !folder.isResource {
                Button("Save a Copy") {
                    if let text = folder.text, let name = folder.path.split(separator: "/").last {
                        BrowserProjectHost.service?.downloadSource(name: String(name), text: text)
                    }
                }
            }
            if folder.conflict {
                Button("Reload") { confirmReload = true }
            } else if !folder.items.isEmpty {
                Button("Retry") { Task { @MainActor in await folder.retry() } }
            }
        }
    }

    private var markers: [BrowserContent.Entry] {
        folder.content?.entries(in: folder.path) ?? []
    }

    private struct Launch: Identifiable {
        let id: String
        let line: Int
        let title: String
        let icon: String
        let perform: () -> Void
    }

    private var launches: [Launch] {
        var result = markers.map { site in
            let line = site.line(in: folder.path) ?? site.line
            return Launch(id: "edit-" + site.id, line: line, title: "Edit \(site.name) at line \(line)",
                          icon: site.symbol) {
                Task { @MainActor in await folder.inspect(site) }
            }
        }
        for site in folder.content?.previews[folder.path] ?? [] {
            let name = site.name.hasPrefix("Preview ") ? site.name : "Preview " + site.name
            let title = "\(name) at line \(site.line)"
            result.append(Launch(id: "preview-\(site.index)", line: site.line, title: title, icon: "eye") {
                guard let text = folder.text, BrowserProgram.previewLocations(text).contains(site) else { return }
                run(.preview(site.index))
            })
        }
        return result.sorted { $0.line < $1.line }
    }

    @ViewBuilder private var contentError: some View {
        if let error = folder.contentError {
            HStack {
                Text(error).font(.footnote)
                Button("Refresh") { Task { @MainActor in await folder.select(folder.selected) } }
                    .disabled(!folder.saved || folder.writingContent)
            }
        }
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let current = markers.first(where: { $0.id == folder.inspecting }) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: current.name).font(.headline).lineLimit(1)
                        Text(folder.guestEditor?.registration.name ??
                             (folder.studio == nil && folder.design == nil && current.media == nil ? "Inspector" : current.editor))
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                Spacer()
                editorOptions.disabled(mediaInput.pending || folder.mediaBusy)
                Button("Done") { if mediaInput.canLeave() { folder.inspecting = nil } }
                    .accessibilityIdentifier("close-editor")
                    .disabled(folder.mediaBusy || mediaInput.committing)
            }
            Divider()
            if let progress = folder.mediaProgress {
                HStack {
                    ProgressView()
                    Text(progress)
                }
                .accessibilityIdentifier("media-progress")
            }
            visualEditor.disabled(folder.mediaBusy)
            if let original = folder.unusedImport {
                Divider()
                Button("Download ZIP Without Original") { download(omitting: original) }
                    .disabled(exporting || !folder.saved || folder.mediaBusy)
                Text("Only this download omits \(original.name). Your project keeps the original.")
                    .font(.caption).foregroundStyle(.secondary)
                if let omissionError { Text(omissionError).font(.callout).foregroundStyle(.red) }
            }
            contentError
        }
        .onChange(of: folder.revision) { _ in omissionError = nil }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func saveAsset(_ media: MediaDocument) -> MediaAssetHandler? {
        guard folder.mediaDirectory != nil else { return nil }
        return { action in
            guard active() else { return }
            Task { @MainActor in await folder.saveMedia(action, original: media) }
        }
    }

    private func deckHost(_ media: MediaDocument) -> DeckCommit.Host? {
        guard case .deck = media, let target = folder.inspecting else { return nil }
        return DeckCommit.Host(revision: {
            active() && folder.inspecting == target ? folder.revision.uuidString : nil
        }, publish: { deck in
            guard let previous = folder.media else { throw DeckCommit.Failure.changed }
            let revision = folder.revision
            let directory = folder.mediaDirectory
            let (source, asset) = try await officeFileWork { () -> (String, MediaPublication?) in
                guard deck.hasNewPictures else { return (try deck.swiftSource(), nil) }
                guard let directory else { throw DeckCommit.Failure.resources }
                let publication = try MediaPublication(.storePictures(.deck(deck)), document: previous, folder: directory)
                return (try publication.document.swiftSource(), publication)
            }
            try Task.checkCancellation()
            guard active(), folder.inspecting == target else { throw DeckCommit.Failure.changed }
            let (installed, saved) = try await folder.publishMedia(source, revision: revision, asset: asset)
            guard case .deck(let stored) = saved else { throw DeckCommit.Failure.changed }
            return .init(revision: installed.uuidString, deck: stored)
        })
    }

    @ViewBuilder private var visualEditor: some View {
        if let media = folder.media {
            MediaEditorView(editing: Binding(get: { folder.media ?? media }, set: { next in
                guard active() else { return }
                Task { @MainActor in await folder.editMedia(next, original: media) }
            }), saveAsset: saveAsset(media), input: mediaInput, deckHost: deckHost(media))
            .availableTools(folder.content?.configuration)
            #if os(WASI)
            .environment(\.packageTools, folder.packageTools)
            #endif
            .id(folder.selected)
            .disabled(folder.writingContent)
        } else if let document = folder.design {
            let revision = folder.revision
            DesignPanel(document: document) { next in
                guard active() else { return }
                Task { @MainActor in await folder.editDesign(next, from: document, revision: revision) }
            }
            .id(document.site.id)
            .disabled(folder.writingContent)
        } else if let studio = folder.studio {
            StudioEditor(editing: Binding(get: { folder.studio ?? studio }, set: { next in
                guard active() else { return }
                Task { @MainActor in await folder.editStudio(next, original: studio) }
            }))
            .id(studio.siteID)
            .disabled(folder.writingContent)
        } else if let site = folder.site {
            #if os(WASI)
            if let entry = folder.guestEditor, let content = folder.content {
                let opening = folder.guestOpening
                let revision = folder.revision
                GuestEditorView(package: folder, entry: entry, index: content.index, siteID: site.id) { grant, reply in
                    guard active() else { throw EditableSource.Failure.stale }
                    try await folder.applyGuest(grant, reply: reply, opening: opening, originalRevision: revision)
                }
                .id([opening, revision])
                .disabled(folder.writingContent)
            } else {
                inspector(site)
            }
            #else
            inspector(site)
            #endif
        }
    }

    private func inspector(_ site: EditableSource.Site) -> some View {
        ScrollView {
            EditableInspector(site: site) { edit, field in
                guard active() else { return }
                Task { @MainActor in await folder.editContent(edit, site: site.id, field: field) }
            }
            .padding()
            .disabled(folder.writingContent)
        }
    }

    @ViewBuilder private func editor(_ slot: Int) -> some View {
        if folder.path != "Editor.swift", folder.paths.contains("Editor.swift"),
           folder.content?.configuration.allowsSource != true {
            visualDocuments
        } else if folder.isResource, folder.text != nil {
            VStack(alignment: .leading, spacing: 8) {
                Label("Read-only resource", systemImage: "lock.fill").font(.headline)
                Text(folder.path)
                Text("Download Swift ZIP to save the package with this file unchanged.")
                    .foregroundColor(.secondary)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if folder.text != nil {
            let buttons = launches
            HStack(alignment: .top, spacing: 0) {
                if !buttons.isEmpty {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(buttons) { launch in
                                Button(action: launch.perform) {
                                    if sizeClass == .compact {
                                        VStack(spacing: 1) {
                                            Image(systemName: launch.icon)
                                            Text(String(launch.line)).font(.caption)
                                        }
                                        .frame(minWidth: 42, minHeight: 44)
                                        .contentShape(Rectangle())
                                    } else {
                                        HStack(spacing: 2) {
                                            Image(systemName: launch.icon)
                                            Text(String(launch.line)).lineLimit(1)
                                        }
                                        .font(.caption)
                                        .frame(width: 44, height: 18)
                                        .contentShape(Rectangle())
                                    }
                                }
                                .help(launch.title)
                                .accessibilityLabel(launch.title)
                                .accessibilityIdentifier("source-line-" + String(launch.line))
                                .disabled(request != nil || !folder.saved || folder.writingContent)
                            }
                        }
                        .accessibilityIdentifier(sizeClass == .compact ? "compact-launches" : "source-launches")
                    }
                    .frame(width: 44)
                    Divider().frame(width: 1)
                }
                source(slot)
            }
            #if os(WASI)
            .accessibilityIdentifier("source-editor-" + folder.id)
            .onAppear { BrowserProjectHost.service?.watchSourceEditor(folder: folder.id) }
            #endif
        }
    }

    private var visualDocuments: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let content = folder.content {
                    Text("Open an Editor").font(.title2)
                    if content.entries.isEmpty {
                        Text("No documents match the editors in Editor.swift.")
                            .foregroundColor(.secondary)
                    }
                    ForEach(content.entries) { entry in
                        Button {
                            Task { @MainActor in await folder.inspect(entry) }
                        } label: {
                            HStack {
                                if entry.media == .deck, case .deck(let deck) = try? content.recipe(entry),
                                   let first = deck.slides.first {
                                    SlidePreview(deck: deck, slide: first, thumbnail: CGSize(width: 112, height: 66))
                                        .modifier(SlidePictureScope())
                                        .allowsHitTesting(false)
                                } else {
                                    Image(systemName: entry.symbol)
                                }
                                VStack(alignment: .leading) {
                                    Text(verbatim: entry.name).font(.headline)
                                    Text(entry.editor).font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                            .padding()
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("open-document-" + entry.id)
                        .disabled(folder.writingContent)
                    }
                } else if folder.contentError == nil {
                    ProgressView("Reading project…")
                }
                if let index = folder.paths.firstIndex(of: "Editor.swift") {
                    Button("Configure Editors") { Task { @MainActor in await folder.select(index) } }
                        .disabled(folder.writingContent)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func source(_ slot: Int) -> some View {
        CodeEditorView(text: Binding(
            get: { folder.text ?? "" },
            set: {
                guard active(), folder.inspecting == nil, slot == folder.selected else { return }
                folder.edit($0, slot: slot)
            }
        ), fileName: folder.path)
        .id(slot)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .disabled(folder.writingContent)
    }

    @ViewBuilder private var editorOptions: some View {
        if !markers.isEmpty {
            Menu {
                if folder.content?.configuration.allowsSource == true {
                    Button("Swift Source") { folder.inspecting = nil }
                }
                if let current = markers.first(where: { $0.id == folder.inspecting }),
                   let declaration = current.declaration, declaration.path != folder.path,
                   let slot = folder.paths.firstIndex(of: declaration.path) {
                    Button("Show Declaration") {
                        Task { @MainActor in await folder.select(slot) }
                    }
                }
                ForEach(markers) { site in
                    #if os(WASI)
                    ForEach(folder.content?.guestEditors(for: site.id) ?? []) { entry in
                        Button(entry.registration.name + " · " + site.name) {
                            Task { @MainActor in
                                guard active() else { return }
                                await folder.inspect(site, showStudio: false, guestID: entry.id)
                            }
                        }
                    }
                    #endif
                    if let design = site.design {
                        Button(design.name + " · " + site.name) { Task { @MainActor in await folder.inspect(site) } }
                    }
                    if site.hasStudio {
                        Button("3D Studio · \(site.name)") { Task { @MainActor in await folder.inspect(site) } }
                    }
                    if let media = site.media {
                        Button("\(media.name) Editor") { Task { @MainActor in await folder.inspect(site) } }
                    } else if site.geometry == nil {
                        Button("Inspector · \(site.name)") {
                            Task { @MainActor in await folder.inspect(site, showStudio: false) }
                        }
                    }
                }
            } label: {
                if sizeClass == .compact { Image(systemName: "slider.horizontal.3") }
                else { Label("Open With", systemImage: "slider.horizontal.3") }
            }
            .accessibilityLabel("Open With")
            .disabled(folder.writingContent)
        }
        if folder.canUndo {
            Button {
                Task { @MainActor in await folder.undoContent() }
            } label: {
                Image(systemName: folder.isRedo ? "arrow.uturn.right" : "arrow.uturn.backward")
            }
            .accessibilityLabel(folder.isRedo ? "Redo" : "Undo")
            .disabled(folder.writingContent || !folder.saved)
        }
    }

    private var actions: some View {
        HStack {
            if let package = folder.package, !package.products.isEmpty {
                Menu {
                    ForEach(package.products) { product in
                        Button {
                            folder.chooseProduct(product.name)
                        } label: {
                            Label(product.name, systemImage: product.name == folder.product ? "checkmark" :
                                    product.kind == .executable ? "play.fill" : "square.stack.3d.up")
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(folder.product).lineLimit(1)
                        Image(systemName: "chevron.down")
                    }
                }
                .accessibilityLabel("Choose Product")
                .accessibilityIdentifier("choose-product")
            } else {
                Text("No Product").foregroundColor(.secondary)
            }
            if request != nil {
                ProgressView()
            } else if folder.package?.executableTargets[folder.product] != nil {
                if ShakerHost.service?.supports("web-run") == true {
                    Button { run(.product(folder.product), onWeb: true) } label: { Image(systemName: "globe") }
                        .accessibilityLabel("Run on the web")
                        .accessibilityIdentifier("run-web")
                        .help("Run on the web")
                        .disabled(!folder.saved)
                }
                Button { run(.product(folder.product)) } label: { Image(systemName: "play.fill") }
                    .accessibilityLabel("Run Product")
                    .help("Run \(folder.product)")
                    .disabled(!folder.saved)
            }
            if request == nil, folder.package?.libraries[folder.product] != nil {
                if folder.canBuildLibrary {
                    Button("Build", systemImage: "hammer") { run(.product(folder.product)) }
                        .accessibilityLabel("Build Product")
                        .disabled(!folder.saved)
                } else {
                    Text("Needs SwiftPM").font(.caption).foregroundColor(.secondary)
                        .help("Download the Swift ZIP to build this library in Xcode or SwiftPM.")
                }
            }
            Spacer()
            if folder.inspecting == nil {
                if !folder.mediaLocations.isEmpty {
                    Button { creatingMedia = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("New Media")
                        .help("Add an image, sound, document, spreadsheet or slide deck")
                        .disabled(!folder.saved || folder.writingContent)
                }
                editorOptions
            }
            if folder.manifest != nil {
                Button { download() } label: { Image(systemName: "square.and.arrow.down") }
                    .accessibilityLabel("Download Swift ZIP")
                    .help("Download the saved Swift package to open in Xcode or SwiftPM")
                    .disabled(exporting || !folder.saved)
            }
            Button { searching = true } label: { Image(systemName: "magnifyingglass") }
                .accessibilityLabel("Open Quickly")
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .help("Find a file in this project")
            Button {
                if sizeClass == .compact { showingFiles = true }
                else {
                    if folder.showContent { folder.useContent(false) }
                    reveal()
                }
            } label: { Image(systemName: "scope") }
                .accessibilityLabel(sizeClass == .compact ? "Show Project Files" : "Reveal in Sidebar")
                .keyboardShortcut("j", modifiers: [.command, .shift])
                .help("Reveal \(folder.path) in the sidebar")
            if request == nil {
                if folder.canRunFile && folder.product.isEmpty {
                    Button("Run File", systemImage: "play.fill") { run(.file) }
                        .help("Run only this SwiftUI app file")
                        .accessibilityIdentifier("run-file")
                }
                if let source = folder.text, preview != nil || folder.canPreview {
                    BrowserPreviewButton(source: source, showing: preview != nil, refresh: preview?.stale == true,
                                         choose: { run(.preview($0)) }, stop: cancel, fail: { diagnostics = $0 })
                        .id(folder.selected)
                }
            }
        }
    }

    private func download(omitting original: ProjectMediaImport? = nil) {
        guard !exporting, let service = BrowserProjectHost.service else { return }
        exporting = true
        omissionError = nil
        Task { @MainActor in
            defer { exporting = false }
            do {
                let archive = try await BrowserPackage.archive(folder, omitting: original)
                if active() { service.downloadZIP(name: "Project.zip", base64: archive.base64EncodedString()) }
            } catch {
                if original != nil { omissionError = error.localizedDescription }
                else { exportError = error.localizedDescription }
            }
        }
    }

    private func closeTerminal() {
        guard let terminal else { return }
        BrowserProjectHost.service?.stopCommand(id: terminal)
        self.terminal = nil
    }

    private func invalidateBuild() {
        request = nil
        retry = nil
        diagnostics = nil
        builtLibrary = nil
    }

    private func cancel() {
        invalidateBuild()
        if preview != nil {
            preview = nil
            ShakerHost.service?.stop()
        }
    }

    private func run(_ action: BrowserProgram.Action, onWeb: Bool = false) {
        guard request == nil, active() else { return }
        if case .preview = action {
            invalidateBuild()
        } else {
            cancel()
        }
        retry = (action, onWeb)
        let id = UUID()
        request = id
        Task { @MainActor in
            defer { if request == id { request = nil } }
            var program: BrowserProgram?
            do {
                let build = try await BrowserProgram(action, in: folder)
                program = build
                if build.commandMain != nil {
                    let token = id.uuidString
                    try await ProjectBuilds.shared.prepareCommand(build, id: token, in: folder) {
                        request == id && active() && build.isCurrent(in: folder)
                    }
                    guard request == id, active() else {
                        BrowserProjectHost.service?.stopCommand(id: token)
                        return
                    }
                    terminal = token
                    return
                }
                if let name = build.libraryModule {
                    let archive = try await ProjectBuilds.shared.library(build, in: folder) {
                        request == id && active() && build.isCurrent(in: folder)
                    }
                    guard request == id, active() else { return }
                    builtLibrary = (name, archive)
                    return
                }
                let url = try await ProjectBuilds.shared.run(project: build.project, source: build.source,
                                                             onWeb: onWeb, browserTarget: !build.targetFiles.isEmpty, beforeLaunch: {
                    try await build.validate(in: folder)
                }) {
                    request == id && active() && build.isCurrent(in: folder)
                }
                guard request == id, active() else { return }
                if let url { webRun = url }
                else if build.previewName != nil { preview = Preview(path: folder.path, program: build) }
                else { running = true }
            } catch {
                if request == id, active() {
                    preview?.stale = true
                    let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
                    diagnostics = program?.diagnostics(message) ?? message
                }
            }
        }
    }
}
#endif
