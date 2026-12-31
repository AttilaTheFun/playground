#if os(macOS) && canImport(ShakerWorkspace) && canImport(Orbit) && canImport(ShakerGLTF) && canImport(ShakerDocument)
import AppKit
import ShakerWorkspace
import SwiftUI
import UniformTypeIdentifiers

@MainActor struct ProjectExportSheet: View {
    private typealias Kind = ProjectExportJob.Kind
    private typealias Model = ProjectExportJob.Model
    private let job: ProjectExportJob
    private let appFiles: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var kind = Kind.sources
    @State private var model: Model
    @State private var format = ProjectExportModel.Format.glb
    @State private var useFolder = false
    @State private var folder: URL?
    @State private var sdk: URL?
    @State private var worker: Task<Void, Error>?
    @State private var issue: String?

    init(package: SwiftPackageFolder?, project: ProjectFile?, product: String, hasUnsavedChanges: Bool,
         runID: String, source: String) {
        let selection = ProjectExportJob(package: package, project: project, product: product,
                                         hasUnsavedChanges: hasUnsavedChanges, runID: runID, source: source)
        job = selection
        appFiles = selection.appFiles
        _model = State(initialValue: selection.models.first ?? .courier)
    }

    private var website: Bool { kind == .website || kind == .android || kind == .apk }
    private var fromFolder: Bool { website && (useFolder || appFiles.isEmpty) }
    private var build: Bool { kind == .dmg || kind == .ipa || kind == .apk || (website && !fromFolder) }
    private var needsSave: Bool {
        if kind == .model && model == .document { return job.hasUnsavedChanges }
        let savedOnly = kind == .sources || (build && !fromFolder && appFiles.count > 1)
        return savedOnly && (job.hasUnsavedChanges || (job.package?.unsavedCount ?? 0) > 0)
    }

    private func label(_ type: Kind) -> String {
        switch type {
        case .sources: job.package == nil ? "Source file (.zip)" : "Swift package (.zip)"
        case .website: "Static website (.zip)"
        case .soundtrack: "Built-in Orbit soundtrack (.wav)"
        case .model: "3D model"
        case .dmg: "Mac disk image (.dmg)"
        case .ipa: "Unsigned iPhone app (.ipa)"
        case .apk: "Unsigned Android app (.apk)"
        case .macProject: "Mac Xcode project (.zip)"
        case .iosProject: "iPhone Xcode project (.zip)"
        case .android: "Android Studio project (.zip)"
        }
    }

    private func modelLabel(_ item: Model) -> String {
        switch item {
        case .courier: "Built-in Orbit courier"
        case .document: job.name
        case .asset(let path): path
        }
    }

    private var details: String {
        switch kind {
        case .sources:
            if job.package == nil { return "Includes the saved file. Open the extracted copy in Shaker." }
            return "Includes saved Swift files, manifests and supported assets up to 10,000 files or 256 MiB. Open the folder in Shaker or Xcode. External dependencies stay separate."
        case .website:
            return "Unzip and serve over HTTPS with the application/wasm MIME type. A built site needs index.html at its root, up to 10,000 files and 256 MiB."
        case .soundtrack:
            return "Shaker renders the six bells and guided flight from its bundled score. Edits to the game won’t change this recording. Stereo PCM, 24 kHz, 16 bit, 44 seconds."
        case .model:
            let origin = model == .courier ? "Edits to the game won’t change the built-in courier. " : ""
            switch format {
            case .glb: return origin + "A single glTF file with materials. Shaker scene animations are included."
            case .obj: return origin + "Static mesh at the first frame with normals, in metres."
            case .stl: return origin + "Binary triangle mesh at the first frame, in millimetres. Check printability in your slicer."
            }
        case .dmg:
            return "Requires Xcode tools and a self-contained SwiftUI app without macros. Builds with swiftc and hdiutil for macOS 14+ (\(ProjectExportApple.macArchitecture)). Unsigned or ad hoc. Sign and notarize in Xcode for distribution."
        case .ipa:
            return "Requires Xcode’s iPhoneOS SDK and a self-contained SwiftUI app without macros. Builds for iOS 17+. The recipient must sign and provision the app in Xcode before installation."
        case .macProject, .iosProject:
            return "Open App.xcodeproj in Xcode. Add any extra dependencies, choose a bundle identifier and select a team before signing or distributing."
        case .android:
            return "Open the unzipped folder in Android Studio. Install the requested SDK and build the APK. Set up your own signing key for distribution."
        case .apk:
            return "Packages an offline WebView app using JDK 17, Android SDK Platform 35 and Build Tools 35.0.0. Sign the APK before installation. Requires Android 8+ and a current WebView."
        }
    }

    private var suffix: String {
        switch kind {
        case .dmg: "dmg"
        case .ipa: "ipa"
        case .apk: "apk"
        case .model: format.rawValue
        case .soundtrack: "wav"
        default: "zip"
        }
    }

    private var filename: String {
        let title: String
        switch kind {
        case .sources: title = job.packageName
        case .website: title = job.name + " Website"
        case .android: title = job.name + " Android"
        case .macProject: title = job.name + " macOS"
        case .iosProject: title = job.name + " iOS"
        case .soundtrack: title = "Orbit - The Lost Chord"
        case .model where model == .courier: title = "Orbit courier"
        case .model: title = ((modelLabel(model) as NSString).lastPathComponent as NSString).deletingPathExtension
        default: title = job.name
        }
        return title + "." + suffix
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("Export \(kind == .sources ? job.packageName : job.name)", systemImage: "square.and.arrow.up")
                .font(.title2.weight(.semibold)).lineLimit(1).padding([.horizontal, .top], 20)
            Form {
                Section {
                    Picker("Export as", selection: $kind) {
                        ForEach(job.kinds, id: \.self) { option in Text(label(option)).tag(option) }
                    }
                    if kind == .model {
                        Picker("Model", selection: $model) {
                            ForEach(job.models, id: \.self) { item in Text(modelLabel(item)).tag(item) }
                        }
                        Picker("Format", selection: $format) {
                            Text("GLB").tag(ProjectExportModel.Format.glb)
                            Text("OBJ").tag(ProjectExportModel.Format.obj)
                            Text("STL").tag(ProjectExportModel.Format.stl)
                        }.pickerStyle(.segmented)
                    }
                    if website, !appFiles.isEmpty {
                        Picker("Website", selection: $useFolder) {
                            Text("Build current app").tag(false)
                            Text("Use a built folder").tag(true)
                        }
                    }
                    if fromFolder {
                        if appFiles.isEmpty {
                            Text("Choose a website you’ve built separately. Shaker uses the files in that folder for this export.")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        LabeledContent("Site folder") {
                            Text(folder?.lastPathComponent ?? "Choose a folder with index.html").lineLimit(1)
                            Button("Choose…", action: chooseFolder)
                        }
                    } else if let entry = appFiles.first, kind != .sources && kind != .model && kind != .soundtrack {
                        if appFiles.count == 1 {
                            LabeledContent("App source", value: entry)
                        } else {
                            DisclosureGroup("\(job.product.isEmpty ? job.name : job.product) · \(appFiles.count) saved Swift files") {
                                ForEach(appFiles, id: \.self) { path in Text(path) }
                            }
                        }
                    }
                    if kind == .apk {
                        LabeledContent("Android SDK") {
                            Text(sdk?.path ?? "Choose a trusted installation").lineLimit(1).truncationMode(.middle)
                            Button("Choose…", action: chooseSDK)
                        }
                    }
                } footer: {
                    Text(details).fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    if needsSave {
                        Label("Save all changes before exporting this copy.", systemImage: "exclamationmark.triangle")
                    } else if kind == .apk {
                        Label("Build runs aapt2, D8 and zipalign from the selected SDK and the system JDK. Only choose tools you trust.", systemImage: "hammer")
                    } else if build {
                        Label("Build only trusted SwiftUI source. Shaker compiles the selected app without running it or signing with your keys.", systemImage: "hammer")
                    } else if fromFolder {
                        Label("Includes supported web files below the selected folder. Review the contents before sharing.", systemImage: "folder")
                    } else {
                        Label("Review the export for private data before sharing.", systemImage: "lock")
                    }
                }.font(.callout).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .disabled(worker != nil)
            .onChange(of: kind) { _, _ in issue = nil }
            .onChange(of: job.runID) { _, _ in worker?.cancel() }
            .onChange(of: job.product) { _, _ in worker?.cancel() }
            .onChange(of: appFiles) { _, _ in worker?.cancel() }
            .onChange(of: job.package?.unsavedCount) { _, _ in worker?.cancel() }
            .onChange(of: job.project?.file) { _, _ in worker?.cancel() }
            .onChange(of: job.source) { _, _ in worker?.cancel() }
            if let issue {
                ScrollView {
                    Text(issue).textSelection(.enabled).font(.callout).foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 82).padding([.horizontal, .bottom], 20)
            }
            Divider()
            HStack {
                if worker != nil {
                    ProgressView().controlSize(.small)
                    Text(build ? "Building…" : "Exporting…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    if let worker { worker.cancel() } else { dismiss() }
                }.keyboardShortcut(.cancelAction)
                Button(build ? "Build and Export…" : "Export…", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(worker != nil || needsSave || (fromFolder && folder == nil) || (kind == .apk && sdk == nil))
            }.padding(16)
        }
        .frame(width: 520, height: (kind == .apk ? 480 : 430) + (issue == nil ? 0 : 90))
        .interactiveDismissDisabled(worker != nil)
        .onDisappear { worker?.cancel() }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Built Website"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folder = url
        issue = nil
    }

    private func chooseSDK() {
        let panel = NSOpenPanel()
        panel.title = "Choose Installed Android SDK"
        panel.message = "Shaker will run tools from this folder when you build. Select a trusted SDK installation outside the project."
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Android")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use SDK"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sdk = url
        issue = nil
    }

    private func save() {
        let panel = NSSavePanel()
        panel.title = label(kind)
        panel.nameFieldStringValue = filename
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: suffix) ?? .data]
        panel.prompt = build ? "Build and Export" : "Export"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.pathExtension.lowercased() == suffix else {
            issue = "Choose a filename ending in .\(suffix)."
            return
        }
        // NSSavePanel prompts before replacing an existing file. A file
        // created or modified during compilation needs fresh consent.
        let destination: ProjectExportDestination
        do { destination = try ProjectExportDestination(approvedBySavePanel: url) } catch {
            issue = error.localizedDescription
            return
        }
        let site = fromFolder ? folder : nil
        let work = Task.detached(priority: .userInitiated) { [job, kind, model, format, sdk] in
            let data = try await job.make(kind, model: model, format: format, site: site, sdk: sdk)
            try Task.checkCancellation()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try destination.write(data)
        }
        worker = work
        issue = nil
        Task {
            defer { worker = nil }
            do {
                try await work.value
                dismiss()
            } catch is CancellationError {
                issue = nil
            } catch {
                issue = error is LocalizedError || error is CocoaError ? error.localizedDescription : String(describing: error)
            }
        }
    }
}
#endif
