#if canImport(ShakerMedia) && (canImport(ShakerWorkspace) || os(WASI) || os(Android))
import Foundation
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif
import SwiftUI

/// The presenting window owns selection and reindexing. On success adopt
/// the new scan into its current package, preserving drafts, then open path.
@MainActor struct NewMediaPanel: View {
    typealias Creation = ProjectMediaOptions

    private let project: String
    private let showsSource: Bool
    private let list: @MainActor () async -> [Creation.Location]
    private let options: @MainActor (Creation.Location) async throws -> [Creation.Source]
    private let path: @MainActor (String, Creation.Location) throws -> String
    private let create: @MainActor (String, Creation.Source, Creation.Location) async throws -> Void
    private let cancel: @MainActor () -> Void

    @State private var locations: [Creation.Location]?
    @State private var destination = 0
    @State private var loaded: Creation.Location?
    @State private var choices: [Creation.Source]?
    @State private var source = Creation.Source.gradient
    @State private var name = ""
    @State private var saving = false
    @State private var failure: String?

    #if canImport(ShakerWorkspace)
    init(package: SwiftPackageFolder, showsSource: Bool, created: @escaping @MainActor (ProjectMediaCreation) -> Void,
         cancel: @escaping @MainActor () -> Void) {
        self.project = package.directory.identity
        self.showsSource = showsSource
        self.cancel = cancel
        self.list = { await Task.detached { ProjectMediaCreation.locations(in: package) }.value }
        self.options = { location in
            try await Task.detached { try ProjectMediaCreation.sources(at: location, in: package) }.value
        }
        self.path = { try ProjectMediaCreation.path(named: $0, at: $1, in: package) }
        self.create = { name, source, location in
            let result = try await Task.detached(priority: .userInitiated) {
                try ProjectMediaCreation(named: name, source: source, at: location, in: package)
            }.value
            created(result)
        }
    }
    #else
    init(project: String, showsSource: Bool,
         list: @escaping @MainActor () async -> [Creation.Location],
         options: @escaping @MainActor (Creation.Location) async throws -> [Creation.Source],
         path: @escaping @MainActor (String, Creation.Location) throws -> String,
         create: @escaping @MainActor (String, Creation.Source, Creation.Location) async throws -> Void,
         cancel: @escaping @MainActor () -> Void) {
        self.project = project
        self.showsSource = showsSource
        self.list = list
        self.options = options
        self.path = path
        self.create = create
        self.cancel = cancel
    }
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("New Media").font(.headline)
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction).disabled(saving)
            }
            if let locations {
                if locations.indices.contains(destination) {
                    let location = locations[destination]
                    if locations.count > 1 {
                        Picker("Target", selection: $destination) {
                            ForEach(Array(locations.indices), id: \.self) { index in
                                let choice = locations[index]
                                Text(verbatim: showsSource ? "\(choice.target) · \(choice.directory)" : choice.target).tag(index)
                            }
                        }
                    } else if showsSource {
                        Text("Target · \(location.target)").font(.subheadline)
                    } else {
                        Text("Choose a starting point and name your document.").font(.subheadline)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        form(location)
                    }
                    .task(id: location) { await load(location) }
                } else {
                    Text("Choose a package with a target that declares ShakerEditor and ShakerMedia.")
                }
            } else { ProgressView() }
            if let failure { Text(failure).foregroundColor(.red) }
        }
        .padding(20)
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .task(id: project) {
            let values = await list()
            guard !Task.isCancelled else { return }
            destination = 0
            locations = values
        }
    }

    @ViewBuilder private func form(_ location: Creation.Location) -> some View {
        if loaded == location, let choices, !choices.isEmpty {
            let nameCheck = Result { try path(name, location) }
            let ready = (try? nameCheck.get()) != nil && choices.contains(source)
            Picker("Start with", selection: $source) {
                ForEach(choices, id: \.self) { choice in
                    Text(verbatim: label(choice)).tag(choice)
                }
            }
            .accessibilityIdentifier("new-media-source")
            .onChange(of: source) { _, _ in failure = nil }
            if case .resource(let file) = source {
                if showsSource { Text(verbatim: file).font(.caption).foregroundStyle(.secondary) }
                Text("The recipe uses the existing file. Editing leaves the original intact.").font(.caption)
            }
            TextField("Document name", text: $name)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("new-media-name")
                .onChange(of: name) { _, _ in failure = nil }
            HStack {
                if case .failure(let error) = nameCheck, !name.isEmpty {
                    Text(nameError(error)).font(.caption).foregroundColor(.red)
                }
                Spacer()
                if saving { ProgressView() }
                Button("Create") { submit(location) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!ready)
                    .accessibilityIdentifier("new-media-create")
            }
        } else if loaded == location, choices != nil {
            Text(Creation.Issue.editor.localizedDescription)
        } else if failure == nil {
            ProgressView()
        }
    }

    private func nameError(_ error: Error) -> String {
        switch error as? Creation.Issue {
        case .duplicate: "That name is already in use."
        case .name: "Try a different name using letters, numbers, spaces, - or _."
        default: error.localizedDescription
        }
    }

    private func label(_ choice: Creation.Source) -> String {
        switch choice {
        case .gradient: "Image · Gradient"
        case .tone: "Audio · Tone"
        case .deck: "Deck · Presentation"
        case .document: "Document · Pages"
        case .spreadsheet: "Spreadsheet · Workbook"
        case .resource(let path):
            (path.lowercased().hasSuffix(".bmp") ? "Image · " : "Audio · ") + String(path.split(separator: "/").last ?? "")
        }
    }

    private func load(_ location: Creation.Location) async {
        loaded = nil
        choices = nil
        failure = nil
        do {
            let options = try await options(location)
            guard !Task.isCancelled else { return }
            source = options.first ?? .gradient
            choices = options
            loaded = location
        } catch {
            guard !Task.isCancelled else { return }
            failure = error.localizedDescription
        }
    }

    private func submit(_ location: Creation.Location) {
        guard !saving, loaded == location, choices?.contains(source) == true,
              (try? path(name, location)) != nil else { return }
        let name = name, source = source
        saving = true
        failure = nil
        Task {
            defer { saving = false }
            do { try await create(name, source, location) }
            catch { failure = error.localizedDescription }
        }
    }
}
#endif
