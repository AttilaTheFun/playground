#if (os(macOS) || os(Linux)) && canImport(ShakerWorkspace)
#if os(macOS)
import AppKit
import Combine
import UniformTypeIdentifiers
#endif
import Foundation
import Observation
import ShakerWorkspace
import SwiftUI

/// The run window owns a single immutable review. Opening, restoring or
/// inspecting a project can never grant approval. Only the button below
/// starts the build, and starting a new run requires a fresh review.
@MainActor @Observable
final class NativeProductRunner {
    let product: String
    private(set) var status = "Reading saved files…"
    private(set) var plan: NativeProductPlan?
    var pendingReview: @MainActor () -> PreviewReview = { PreviewReview() }
    private(set) var pendingFiles = [String]()
    private(set) var isActive = false
    private(set) var acceptsInput = false
    private(set) var transcript = ""
    private(set) var revision = 0
    private(set) var inputError: String?
    private let package: SwiftPackageFolder
    private let buildOnly: Bool
    private var stopped = false
    private var prepared = false
    private var grants: [PackageDirectory] = []
    private(set) var requestedFolder: URL?
    #if os(macOS)
    private var scopes: [URL] = []
    #endif
    private var job: Task<Void, Never>?
    private var execution: NativeProductExecution?
    private var output = Data()

    init(package: SwiftPackageFolder, product: String, buildOnly: Bool = false) throws {
        guard package.summary?.products.contains(where: { $0.name == product }) == true else {
            throw NativeProductPlan.Issue.unsupported
        }
        self.package = package
        self.product = product
        self.buildOnly = buildOnly
    }

    @concurrent private static func read(_ package: SwiftPackageFolder, _ product: String,
                                         _ buildOnly: Bool, _ grants: [PackageDirectory]) async throws -> NativeProductPlan {
        try NativeProductPlan(package: package, product: product, buildOnly: buildOnly, localPackages: grants)
    }

    private func finishReading() {
        requestedFolder = nil
        grants.removeAll()
        #if os(macOS)
        for url in scopes { url.stopAccessingSecurityScopedResource() }
        scopes.removeAll()
        #endif
    }

    // Each grant is for the exact path named in the current dependency
    // graph. The resulting review owns bytes and needs no continuing access.
    fileprivate func include(_ url: URL) async {
        guard !stopped, !isActive, plan == nil, let request = requestedFolder else { return }
        #if os(macOS)
        let scoped = url.startAccessingSecurityScopedResource()
        #endif
        do {
            guard let folder = try PackageDirectory(opening: url, matching: request.path),
                  grants.count < 32, !grants.contains(where: { $0.identity == folder.identity }) else {
                throw ProjectError.unsafeFile
            }
            #if os(macOS)
            if scoped { scopes.append(url) }
            #endif
            grants.append(folder)
            requestedFolder = nil
            prepared = false
            status = "Reading saved files…"
            await prepare()
        } catch {
            #if os(macOS)
            if scoped { url.stopAccessingSecurityScopedResource() }
            #endif
            status = "Choose the exact package folder shown below."
        }
    }

    fileprivate func prepare() async {
        guard !stopped, !prepared else { return }
        prepared = true
        do {
            let before = pendingReview()
            let snapshot = try await Self.read(package, product, buildOnly, grants)
            finishReading()
            guard !stopped, !Task.isCancelled else { return }
            // An agent may write while the files are being read. A one-time
            // native build must never clear or authorize preview marks.
            let after = pendingReview()
            let marks = before == after ? before : PreviewReview(paths: before.paths + after.paths)
            pendingFiles = snapshot.pendingFiles(in: marks)
            plan = snapshot
            status = "Review before building"
        } catch NativeProductPlan.Issue.localPackage(let name, let url) {
            guard !stopped, !Task.isCancelled else { finishReading(); return }
            requestedFolder = url
            status = "This product also needs the “\(name)” package."
        } catch {
            finishReading()
            if !stopped { status = error.localizedDescription }
        }
    }

    fileprivate func approve() {
        guard !stopped, !isActive, let snapshot = plan else { return }
        plan = nil
        isActive = true
        status = "Preparing build…"
        let run = NativeProductExecution(approved: snapshot)
        execution = run
        job = Task { [weak self] in
            do {
                let code = try await run.run { [weak self] event in
                    await self?.receive(event)
                }
                self?.finish(snapshot.buildOnly ? "Build succeeded" : "Exited with status \(code)")
            } catch {
                self?.finish(error.localizedDescription)
            }
        }
    }

    private func receive(_ event: NativeProductExecution.Event) {
        guard !stopped else { return }
        switch event {
        case .building:
            status = "Building with SwiftPM…"
        case .running:
            status = "Running"
            acceptsInput = true
            #if os(macOS)
            if let pid = execution?.applicationProcessIdentifier { revealApplication(pid) }
            #endif
        case .output(let bytes):
            output.append(bytes)
            let limit = 256 * 1024
            if output.count > limit { output.removeFirst(output.count - limit) }
            // Decode the retained bytes together so a UTF-8 scalar split
            // across two terminal reads can finish on the next update.
            transcript = String(decoding: output, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
            revision += 1
        }
    }

    #if os(macOS)
    // Only transfer focus while the person who pressed Run is still waiting
    // in this window. SwiftUI registers its application after posix_spawn.
    private func revealApplication(_ pid: pid_t) {
        guard let window = NSApp.keyWindow, window.identifier?.rawValue == "Shaker.Product" else { return }
        Task { [weak self, weak window] in
            for _ in 0..<50 {
                guard window?.isKeyWindow == true, NSApp.isActive,
                      self?.execution?.applicationProcessIdentifier == pid else { return }
                if let app = NSRunningApplication(processIdentifier: pid),
                   app.activationPolicy == .regular, app.isFinishedLaunching, !app.isTerminated {
                    NSApp.yieldActivation(to: app)
                    app.activate(options: [])
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    #endif

    fileprivate func send(_ text: String) -> Bool {
        guard acceptsInput else { return false }
        do {
            try execution?.send(text)
            inputError = nil
            return true
        } catch {
            inputError = error.localizedDescription
            return false
        }
    }

    private func finish(_ message: String) {
        isActive = false
        acceptsInput = false
        job = nil
        execution = nil
        if !stopped { status = message }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        finishReading()
        plan = nil
        execution?.stop()
        job?.cancel()
        status = "Stopped"
        finish(status)
    }
}

struct NativeProductPanel: View {
    let runner: NativeProductRunner
    @State private var line = ""
    @State private var filesExpanded = false
    @State private var inspecting: String?
    @State private var page = 0
    #if os(macOS)
    @State private var choosing = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(runner.product).font(.headline)
                Spacer()
                if runner.isActive {
                    Button("Stop", systemImage: "stop.fill") { runner.stop() }
                        .accessibilityIdentifier("native-product-stop")
                }
            }
            Text(runner.status).foregroundStyle(.secondary)
                .accessibilityIdentifier("native-product-status")
            Divider()
            if let requested = runner.requestedFolder {
                choosePackage(requested)
            } else if let plan = runner.plan {
                if let path = inspecting, let content = plan.reviewPage(for: path, page: page) {
                    fileView(path, content)
                } else {
                    review(plan)
                }
            } else {
                terminal
            }
        }
        .padding()
        .task { await runner.prepare() }
        .onDisappear { runner.stop() }
        #if os(macOS)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            guard case .success(let folder) = result else { return }
            Task { await runner.include(folder) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            runner.stop()
        }
        #endif
    }

    private func choosePackage(_ requested: URL) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Include a local package", systemImage: "folder.badge.plus").font(.title3.bold())
            Text(verbatim: requested.path).font(.callout.monospaced()).textSelection(.enabled)
            Text("Shaker needs to read this folder to prepare the build. You’ll review the files before any code runs. Access ends when the review is ready or cancelled.")
            Spacer()
            HStack {
                Button("Cancel") { runner.stop() }
                Spacer()
                #if os(macOS)
                Button("Choose Package Folder…") { choosing = true }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("native-product-choose")
                #else
                Button("Include This Folder Once") {
                    Task { await runner.include(requested) }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("native-product-choose")
                #endif
            }
        }
    }

    private func review(_ plan: NativeProductPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Do you trust this project?", systemImage: "exclamationmark.triangle")
                        .font(.title3.bold())
                    Text(verbatim: plan.project.path).textSelection(.enabled)
                    if !runner.pendingFiles.isEmpty {
                        Text("Agent edits awaiting review").font(.headline)
                            .accessibilityIdentifier("native-product-pending")
                        ForEach(runner.pendingFiles, id: \.self) { path in
                            if plan.files[path] != nil {
                                fileButton(path, pending: true)
                            } else {
                                Text(verbatim: path + " · Outside this build").font(.callout.monospaced())
                            }
                        }
                        Divider()
                    }
                    buildDetails(plan)
                    DisclosureGroup("Review \(plan.files.count) files including the generated manifest", isExpanded: $filesExpanded) {
                        ForEach(plan.files.keys.sorted(), id: \.self) { path in
                            fileButton(path, pending: false)
                        }
                    }
                    .accessibilityIdentifier("native-product-files")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Cancel") { runner.stop() }
                Spacer()
                Button(plan.buildOnly ? "Trust and Build Once" : "Trust, Build and Run Once") { runner.approve() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("native-product-approve")
            }
        }
    }

    @ViewBuilder private func buildDetails(_ plan: NativeProductPlan) -> some View {
        Text("SwiftPM will build a temporary copy of the saved files with a generated manifest. Native code can access files and the network with Shaker’s permissions.")
        if plan.usesMacros {
            Text("Compiler macros can run code during this build.").font(.callout.bold())
        }
        if !plan.localPackages.isEmpty {
            DisclosureGroup("Local packages (\(plan.localPackages.count))") {
                ForEach(plan.localPackages, id: \.self) { url in
                    Text(verbatim: url.path).font(.callout.monospaced()).textSelection(.enabled)
                }
            }
        }
        if !plan.dependencies.isEmpty {
            Text("SwiftPM can download and execute code from these releases and their dependencies.")
            ForEach(plan.dependencies, id: \.self) { release in
                Text(verbatim: release).font(.callout.monospaced()).textSelection(.enabled)
            }
        }
    }

    private func fileButton(_ path: String, pending: Bool) -> some View {
        Button {
            page = 0
            inspecting = path
        } label: {
            Text(verbatim: path).font(.callout.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier((pending ? "native-product-pending-" : "native-product-file-") + path)
    }

    private func fileView(_ path: String, _ content: NativeProductPlan.ReviewPage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button("Back to Review") { inspecting = nil }
                .accessibilityIdentifier("native-product-back")
            Text(verbatim: path).font(.headline).textSelection(.enabled)
            if path == "Package.swift" || path.hasSuffix("/Package.swift") {
                Text("Generated build manifest").foregroundStyle(.secondary)
            }
            if content.isHex { Text("Binary data in hexadecimal").foregroundStyle(.secondary) }
            ScrollView {
                Text(verbatim: content.text.isEmpty ? "Empty file" : content.text)
                    .font(.callout.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("native-product-contents")
            }
            .id(page)
            if content.pageCount > 1 {
                HStack {
                    Button("Previous") { page -= 1 }.disabled(page == 0)
                    Text("Page \(page + 1) of \(content.pageCount)")
                    Button("Next") { page += 1 }.disabled(page + 1 == content.pageCount)
                }
            }
        }
    }

    private var terminal: some View {
        // Subscribe in the observed view. The scroll reader keeps its own
        // content closure while the command emits successive chunks.
        let transcript = runner.transcript
        let revision = runner.revision
        return VStack(alignment: .leading) {
            ScrollViewReader { scroll in
                ScrollView {
                    Text(verbatim: transcript)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("Terminal output")
                        .accessibilityValue(Text(verbatim: transcript))
                        .accessibilityIdentifier("native-product-output")
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: revision) { _, _ in scroll.scrollTo("end", anchor: .bottom) }
            }
            if runner.acceptsInput {
                HStack {
                    TextField("Standard input", text: $line)
                        .font(.body.monospaced())
                        .onSubmit(submit)
                        .accessibilityIdentifier("native-product-input")
                    Button("Send", action: submit)
                    Button("End input") { _ = runner.send("\u{04}") }
                }
                if let message = runner.inputError { Text(message).foregroundStyle(.red) }
            }
        }
    }

    private func submit() {
        if runner.send(line + "\n") { line = "" }
    }
}
#endif
