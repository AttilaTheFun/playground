#if canImport(ShakerEditor) && canImport(ShakerWorkspace) && canImport(ShakerMedia)
import Foundation
import Observation
import ShakerEditor
import ShakerEditorDescription
import ShakerMedia
import ShakerWorkspace
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// One editing authority per open package. A visual editor has the same
/// source buffer, stale-edit check and history as the text and agent editors.
@MainActor @Observable final class CreativeSession {
    typealias Item = ProjectContent.Item
    typealias Write = (ProjectContent, String, String) throws -> SourceDraft
    private(set) var content: ProjectContent?
    @ObservationIgnored let previews = ContentProjections()
    private(set) var package: SwiftPackageFolder?
    private(set) var selection: String?
    private(set) var path = ""
    private(set) var value: StudioDocument?
    private(set) var recipe: MediaDocument?
    let mediaInput = PendingEditorInput()
    private(set) var readingMedia = false
    private(set) var savingAsset = false
    @ObservationIgnored private var assetJob: Task<Void, Never>?
    @ObservationIgnored var prepareAsset: ((String) throws -> SwiftPackageFolder)?
    @ObservationIgnored var adoptAsset: ((SwiftPackageFolder) throws -> SwiftPackageFolder)?
    @ObservationIgnored private var originalMedia: ProjectMedia?
    @ObservationIgnored private var contextRead: Task<Void, Never>?
    @ObservationIgnored private var mediaRead: Task<Void, Never>?
    private(set) var message: String?
    @ObservationIgnored private var rejectedSelection: String?
    private(set) var available = false
    var presented = false {
        didSet {
            if !presented {
                guestReview = UUID()
                cancelAsset()
            }
        }
    }
    @ObservationIgnored var write: Write?
    @ObservationIgnored var history: ((Bool) -> Void)?
    @ObservationIgnored var chooseSource: ((String) -> Void)?
    @ObservationIgnored var newMedia: (() -> Void)?
    private var hasMediaLocation = false
    var canCreateMedia: Bool {
        guard hasMediaLocation, let content, content.problem == nil,
              package?.hasDraft("Editor.swift") == false else { return false }
        return content.configuration.allowsNewMedia
    }
    private(set) var guestReview = UUID()
    @ObservationIgnored private var request = UUID() {
        didSet { guestReview = UUID() }
    }
    var item: Item? { content?.items.first { $0.id == selection } }
    var choices: [Item] { content?.items(in: path) ?? [] }
    var showsSource: Bool { content?.configuration.allowsSource ?? false }
    var site: EditableSource.Site? {
        guard let current = item else { return nil }
        switch current.mode {
        case .inspector(let id), .design(let id), .extensionEditor(let id): return content?.index.sites.first { $0.id == id }
        default: return nil
        }
    }

    /// File reads and source scanning are never performed on the UI thread.
    func refresh(folder: SwiftPackageFolder, path: String, draft: SourceDraft,
                 typing: Bool, rescan: Bool) async {
        let token = UUID()
        request = token
        self.path = path
        package = folder
        if rescan || content == nil {
            let supported = await Task.detached {
                !ProjectMediaCreation.locations(in: folder).isEmpty
            }.value
            guard token == request, !Task.isCancelled else { return }
            hasMediaLocation = supported
        }
        if typing {
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
        }
        guard token == request, !Task.isCancelled else { return }
        let old = rescan ? nil : content
        if let old, old.includes(draft, at: path) { return }
        do {
            let work = Task.detached(priority: .userInitiated) {
                if let old, path != "Package.swift", old.sources[path] != nil {
                    return old.replacingSource(at: path, with: draft.text, revision: draft.revision)
                }
                return try ProjectContent.read(folder, replacing: path, with: draft)
            }
            let current = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            guard token == request, !Task.isCancelled else { return }
            install(current)
        } catch is CancellationError {
        } catch {
            if token == request { message = error.localizedDescription }
        }
    }

    func invalidate() {
        request = UUID()
        available = false
        package = nil
        content = nil
        write = nil
        history = nil
        prepareAsset = nil
        adoptAsset = nil
        chooseSource = nil
        newMedia = nil
        hasMediaLocation = false
        dismiss()
    }

    func present(_ entry: Item) {
        guard let content, content.items.contains(entry), mediaInput.canLeave() else { return }
        if selection != entry.id {
            guestReview = UUID()
            cancelAsset()
            value = nil
        }
        selection = entry.id
        rejectedSelection = nil
        message = nil
        updateValue()
        presented = true
        #if os(macOS)
        CreativeWindow.present(self)
        #endif
    }

    func dismiss() {
        #if os(macOS)
        CreativeWindow.close(self)
        #endif
        cancelMediaRead()
        presented = false
        selection = nil
        value = nil
        recipe = nil
    }

    func showSource(_ path: String) {
        guard showsSource else { return }
        chooseSource?(path)
        dismiss()
    }

    private func install(_ current: ProjectContent, edited: MediaDocument? = nil) {
        let previous = item
        content = current
        available = true
        message = rejectedSelection != nil && rejectedSelection == selection
            ? "The source changed. Your edit wasn’t applied. Check the updated values and try again." : nil
        rejectedSelection = nil
        // An agent can supply a literal outside Studio's range. Keep the same
        // declaration open for correction without showing a substitute model.
        if item == nil, let previous, case .studio(let id, declaration: true) = previous.mode,
           let inspector = current.representations(of: previous).first(where: { $0.mode == .inspector(id) }) {
            selection = inspector.id
            message = "3D Studio can’t show the current values. Review them in Inspector or undo the change."
        }
        updateValue(edited: edited)
    }

    private func cancelMediaRead() {
        contextRead?.cancel()
        contextRead = nil
        mediaRead?.cancel()
        mediaRead = nil
        readingMedia = false
        originalMedia = nil
    }

    private func updateValue(edited: MediaDocument? = nil) {
        // Edits retain their already resolved input. Undo, switching projects
        // and source changes resolve a fresh snapshot off the main actor.
        if let edited, let entry = item, entry.mode == .media,
           let parsed = content?.media(entry), parsed.resourcePaths == edited.resourcePaths,
           edited.resourcePaths == (originalMedia?.paths ?? []) {
            recipe = edited
            return
        }
        cancelMediaRead()
        recipe = nil
        guard let entry = item, let content else { value = nil; return }
        if let model = content.studio(entry) {
            guard let location = entry.declaration, let package,
                  package.inventory?.resourcePaths.contains(location.companionPath) == true else {
                value = model
                return
            }
            // Keep the previous coherent frame until the new input has
            // finished validation, so a one-field edit never resets the camera.
            if value?.siteID != model.siteID || value?.companion == nil { value = model }
            contextRead = Task { [weak self] in
                let work = Task.detached(priority: .userInitiated) {
                    try content.studioWithContext(entry, in: package)
                }
                let result = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
                guard !Task.isCancelled, let self, selection == entry.id else { return }
                contextRead = nil
                switch result {
                case .success(let assembled): value = assembled ?? model
                case .failure(let error):
                    value = model
                    message = error.localizedDescription
                }
            }
            return
        }
        value = nil
        guard let document = content.media(entry) else { return }
        guard !document.resourcePaths.isEmpty else { recipe = document; return }
        guard let package else { message = MediaFailure.invalidResource.localizedDescription; return }
        readingMedia = true
        mediaRead = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { try ProjectMedia(document, in: package) }
            let result = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard !Task.isCancelled, let self, selection == entry.id else { return }
            readingMedia = false
            mediaRead = nil
            switch result {
            case .success(let snapshot):
                originalMedia = snapshot
                recipe = snapshot.document
            case .failure(let error):
                message = error.localizedDescription
            }
        }
    }

    func applyField(_ action: EditableSource.Edit, field: String, siteID: String) {
        do {
            guard let content else { throw EditableSource.Failure.stale }
            let replacement = try content.rewrite(action, siteID: siteID, field: field)
            try apply(replacement.source, path: replacement.path)
        } catch { message = error.localizedDescription }
    }

    func applyGuest(_ guest: WasmEditorSession, reply: Data, opening: UUID, selected: Item) throws {
        guard presented, guestReview == opening, item == selected, let content,
              case .extensionEditor = selected.mode else { throw EditableSource.Failure.stale }
        let change = try content.rewrite(reply, from: guest)
        guard change.path == selected.path else { throw EditableSource.Failure.stale }
        try apply(change.source, path: change.path)
    }

    func changeDesign(_ next: DesignDocument.Model, from original: DesignDocument) {
        do {
            guard presented, let item, let content, content.design(item) == original
            else { throw EditableSource.Failure.stale }
            if let change = try content.rewrite(next, from: original) {
                try apply(change.source, path: change.path)
            }
        } catch { message = error.localizedDescription }
    }

    func changeModel(_ next: StudioDocument) {
        guard let item, let change = next.change, let content else { return }
        if case .studio(_, declaration: true) = item.mode {
            applyField(change.edit, field: change.field, siteID: change.siteID)
            return
        }
        do {
            guard let text = content.sources[item.path] else { throw EditableSource.Failure.stale }
            try apply(next.replacing(in: text), path: item.path)
        } catch { message = error.localizedDescription }
    }

    var assetHandler: MediaAssetHandler? {
        guard let package, let item, let recipe, item.mode == .media,
              ProjectMediaSave.destination(for: item.path, in: package) != nil else { return nil }
        let opening = request
        return { [weak self] action in
            guard let self, self.selection == item.id, self.presented else { return }
            guard self.request == opening, self.recipe == recipe else {
                self.message = "The recipe changed. Choose the asset again."
                return
            }
            self.saveAsset(action)
        }
    }

    private func cancelAsset() {
        assetJob?.cancel()
        assetJob = nil
        savingAsset = false
    }

    private func saveAsset(_ action: MediaAssetAction) {
        guard presented, !savingAsset, let entry = item, entry.mode == .media, let document = recipe,
              let source = content?.sources[entry.path], let prepareAsset else { return }
        let folder: SwiftPackageFolder
        do { folder = try prepareAsset(entry.path) }
        catch { message = error.localizedDescription; return }
        let token = request
        let previous = originalMedia
        savingAsset = true
        message = nil
        assetJob = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                try previous?.check(in: folder)
                guard try folder.open(entry.path).original.elementsEqual(source.utf8) else { throw ProjectError.conflict }
                let result = try ProjectMediaSave(action, document: document, sourcePath: entry.path, in: folder)
                try previous?.check(in: result.package)
                try result.snapshot.check(in: result.package)
                guard try result.package.open(entry.path).original.elementsEqual(source.utf8) else { throw ProjectError.conflict }
                return result
            }
            let output = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard !Task.isCancelled, let self else { return }
            defer { savingAsset = false; assetJob = nil }
            do {
                guard presented, selection == entry.id, request == token, recipe == document,
                      let adoptAsset else { throw EditableSource.Failure.stale }
                let result = try output.get()
                package = try adoptAsset(result.package)
                originalMedia = result.snapshot
                do { try apply(result.source, path: entry.path, edited: result.snapshot.document) }
                catch { originalMedia = previous; throw error }
            } catch { message = error.localizedDescription }
        }
    }

    func changeMedia(_ next: MediaDocument) {
        guard let item, item.mode == .media else { return }
        if next.hasNewPictures {
            guard let save = assetHandler else {
                message = "Add a Resources folder to the target before importing pictures."
                return
            }
            save(.storePictures(next))
            return
        }
        do {
            if let originalMedia {
                guard let package else { throw MediaFailure.invalidResource }
                try originalMedia.check(in: package)
            }
            try apply(next.swiftSource(), path: item.path, edited: next)
        } catch { message = error.localizedDescription }
    }

    private func apply(_ text: String, path: String, edited: MediaDocument? = nil) throws {
        guard let snapshot = content, let write, let old = snapshot.sources[path],
              text.utf8.count <= 8 * 1024 * 1024 else { throw EditableSource.Failure.stale }
        guard !text.utf8.elementsEqual(old.utf8) else { return }
        let draft: SourceDraft
        do { draft = try write(snapshot, path, text) }
        catch EditableSource.Failure.stale {
            rejectedSelection = selection
            throw EditableSource.Failure.stale
        }
        rejectedSelection = nil
        request = UUID()
        self.path = path
        let next = snapshot.replacingSource(at: path, with: draft.text, revision: draft.revision)
        install(next, edited: edited)
    }
}

struct CreativeEditor: View {
    let session: CreativeSession

    @ViewBuilder private var bodyContent: some View {
        if let item = session.item, let document = session.content?.design(item) {
            DesignPanel(document: document) { next in
                session.changeDesign(next, from: document)
            }.id(item.id)
        } else if let model = session.value {
            StudioEditor(editing: EditorBinding(get: { session.value ?? model }, set: { session.changeModel($0) }))
        } else if session.readingMedia {
            ProgressView("Opening media…")
        } else if let media = session.recipe {
            let selection = session.selection
            MediaEditorView(editing: EditorBinding(get: { session.recipe ?? media }, set: {
                guard session.selection == selection, session.recipe == media else { return }
                session.changeMedia($0)
            }), saveAsset: session.assetHandler, input: session.mediaInput)
                .id(selection)
                .disabled(session.savingAsset)
                .overlay { if session.savingAsset { ProgressView("Saving resource…").padding().background(.regularMaterial) } }
        } else if let content = session.content, let item = session.item, let site = session.site,
                  let entry = content.guest(for: item, inventory: session.package?.inventory) {
            #if canImport(WasmKit) && canImport(IsomerSwiftUI)
            // Invalidate before asynchronous re-indexing. A later Undo can
            // restore identical source while an old review is still visible.
            let opening = session.guestReview
            GuestEditorView(package: session.package, entry: entry, index: content.index, siteID: site.id) {
                try session.applyGuest($0, reply: $1, opening: opening, selected: item)
            }.id(opening)
            #else
            ContentUnavailableView(entry.registration.name, systemImage: "puzzlepiece.extension",
                                   description: Text("This host cannot run Wasm editors. Open Inspector for this declaration."))
            #endif
        } else if let site = session.site {
            ScrollView {
                EditableInspector(site: site) { action, field in
                    session.applyField(action, field: field, siteID: site.id)
                }
                .padding(20).frame(maxWidth: 580)
            }
        } else {
            ContentUnavailableView("Editor unavailable", systemImage: "pencil.slash",
                                   description: Text("The current source has no matching editable declaration."))
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let error = session.message {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout).padding(10)
                }
                bodyContent.id(session.selection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(session.item?.name ?? "Editor")
            .inlineTitle()
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .topBarLeading) {
                    Button { if session.mediaInput.canLeave() { session.dismiss() } } label: { Label("Close", systemImage: "xmark") }
                }
                #endif
                ToolbarItemGroup(placement: .primaryAction) {
                    if let item = session.item, let options = session.content?.representations(of: item), options.count > 1 {
                        Menu {
                            ForEach(options) { option in
                                Button { session.present(option) } label: {
                                    Label(option.editor, systemImage: option == item ? "checkmark" : option.symbol)
                                }
                            }
                        } label: { Label("Open With", systemImage: "square.and.pencil") }
                        .help("Open With")
                    }
                    if session.showsSource, let path = session.item?.path {
                        Button { if session.mediaInput.canLeave() { session.showSource(path) } } label: {
                            Label("Show Source", systemImage: "swift").editorLabelStyle()
                        }
                    }
                    Button { session.history?(false) } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward").editorLabelStyle()
                    }
                    Button { session.history?(true) } label: {
                        Label("Redo", systemImage: "arrow.uturn.forward").editorLabelStyle()
                    }
                }
            }
        }
    }
}

#if os(macOS)
/// Studio and instrument windows are independent of Run. Closing an editor
/// does not stop the built product, reset a live preview, or detach an agent.
@MainActor final class CreativeWindow: NSObject, NSWindowDelegate {
    private static var active: CreativeWindow?
    private let window: NSWindow
    private weak var session: CreativeSession?

    private init(_ session: CreativeSession) {
        self.session = session
        let hosted = NSHostingController(rootView: CreativeEditor(session: session))
        window = NSWindow(contentViewController: hosted)
        super.init()
        window.title = session.item?.name ?? "Editor"
        window.styleMask = [.titled, .resizable, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 580, height: 400)
        window.setContentSize(NSSize(width: 1040, height: 680))
        window.center()
        window.delegate = self
    }

    static func present(_ session: CreativeSession) {
        if active?.session !== session {
            active?.window.close()
            active = CreativeWindow(session)
        }
        active?.window.title = session.item?.name ?? "Editor"
        active?.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func close(_ session: CreativeSession) {
        if active?.session === session { active?.window.close() }
    }

    static func editHistory(in window: NSWindow?, redo: Bool) -> Bool {
        guard let active, active.window === window, let handler = active.session?.history else { return false }
        handler(redo)
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        session?.mediaInput.canLeave() ?? true
    }

    func windowWillClose(_ notification: Notification) {
        if Self.active === self { Self.active = nil }
        session?.presented = false
    }
}
#endif
#endif
