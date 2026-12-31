#if canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace

/// A snapshot of the editor selection. The only executable input is the
/// source shown in the sheet, and only for explicit build destinations.
struct ProjectExportJob: Sendable {
    let package: SwiftPackageFolder?
    let project: ProjectFile?
    let product: String
    let hasUnsavedChanges: Bool
    let runID: String
    let source: String

    enum Kind: String, Sendable {
        case sources, website, model, soundtrack, dmg, ipa, macProject, iosProject, apk, android
    }

    enum Model: Hashable, Sendable {
        case courier, document, asset(String)
    }

    var packageName: String {
        let raw = package?.summary?.name ?? package?.root.lastPathComponent
            ?? project?.file.deletingPathExtension().lastPathComponent ?? "App"
        let clean = String(raw.filter { $0.isLetter || $0.isNumber || " -_".contains($0) }.prefix(48))
            .trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "App" : clean
    }

    /// A multi-app package needs stable install IDs even for products like
    /// Blue-App and BlueApp that have the same slug. Hash the exact names
    /// with FNV-1a so moving the package or adding a sibling won't change them.
    private var productID: UInt64? {
        guard let summary = package?.summary, summary.executables.count > 1,
              summary.executableTargets[product] != nil else { return nil }
        return (summary.name + "\0" + product).utf8.reduce(UInt64(0xcbf29ce484222325)) {
            ($0 ^ UInt64($1)) &* 0x100000001b3
        }
    }

    var name: String {
        guard let names = package?.summary?.executables, names.count > 1,
              let index = names.firstIndex(of: product) else { return packageName }
        // Keep filenames distinct on case-insensitive volumes and within
        // the Apple exporter's 42-character label. Products can't contain spaces.
        func label(_ name: String) -> String {
            String(name.prefix(42)).replacingOccurrences(of: "_", with: "-")
        }
        let title = label(product)
        let key = title.lowercased()
        guard names.contains(where: { $0 != product && label($0).lowercased() == key })
        else { return title }
        let suffix = " \(index + 1)"
        return String(title.prefix(42 - suffix.count)) + suffix
    }

    func androidProject(site: [String: Data]) throws -> [String: Data] {
        try ProjectNative.android(site: site, name: name, productID: productID)
    }

    func appleProject(source: String, platform: String) throws -> [String: Data] {
        try ProjectNative.apple(source: source, name: name, platform: platform, productID: productID)
    }

    var orbit: Bool {
        guard let package else { return false }
        if hasUnsavedChanges, project?.file == package.root.appendingPathComponent("Package.swift") { return false }
        let selected = product.isEmpty && package.summary?.executables == ["Orbit"] ? "Orbit" : product
        return ProjectProgram.example(in: package, product: selected) == .orbit
    }

    var models: [Model] {
        var list: [Model] = orbit ? [.courier] : []
        if package == nil, project?.file.pathExtension.lowercased() == "shaker" { list.append(.document) }
        for path in package?.inventory?.resourcePaths.sorted() ?? []
        where ["shaker", "glb", "stl"].contains((path as NSString).pathExtension.lowercased()) {
            list.append(.asset(path))
        }
        return list
    }

    /// Restrict implicit product selection to the single-executable case.
    /// File membership comes from the folder's index, never a manifest path.
    var appFiles: [String] {
        ProjectExportInput.appFiles(package: package, project: project, product: product,
                                    hasUnsavedChanges: hasUnsavedChanges)
    }

    var kinds: [Kind] {
        var list: [Kind] = [.sources]
        if !models.isEmpty { list.append(.model) }
        if orbit { list.append(.soundtrack) }
        let files = appFiles
        if !files.isEmpty {
            list += [.website, .dmg, .ipa, .apk]
            if files.count == 1 { list += [.macProject, .iosProject] }
            list.append(.android)
        } else if package != nil { list += [.website, .apk, .android] }
        return list
    }
}

#if os(macOS) && canImport(Orbit) && canImport(ShakerGLTF) && canImport(ShakerDocument)
import Orbit

extension ProjectExportJob {
    private func appSource() throws -> ProjectExportInput {
        try ProjectExportInput(package: package, project: project, product: product,
                               hasUnsavedChanges: hasUnsavedChanges, source: source)
    }

    private func savedProduct() throws -> ProjectProgram? {
        guard let package, appFiles.count > 1 else { return nil }
        return try ProjectExportInput.savedProduct(package: package, project: project, product: product,
                                                    hasUnsavedChanges: hasUnsavedChanges, source: source)
    }

    private func model(_ choice: Model, format: ProjectExportModel.Format) throws -> Data {
        let data: Data
        switch choice {
        case .courier:
            guard orbit else { throw ProjectExportError.changed }
            data = try ProjectExportModel.encode(ProjectExportModel.courier(), as: format)
        case .document:
            guard let project, !hasUnsavedChanges, !project.hasUnsavedChanges,
                  project.file.pathExtension.lowercased() == "shaker" else { throw ProjectExportError.changed }
            var stored = project
            guard try !stored.refresh() else { throw ProjectExportError.changed }
            let scene = try ProjectExportModel.model(data: project.original, extension: "shaker")
            data = try ProjectExportModel.encode(scene, as: format)
        case .asset(let path):
            guard let package else { throw ProjectExportError.changed }
            let input = try ProjectExport.model(path, in: package)
            let scene = try ProjectExportModel.model(data: input, extension: (path as NSString).pathExtension)
            data = try ProjectExportModel.encode(scene, as: format)
        }
        try ProjectExport.checkForPrivateMaterial(data, name: "Model." + format.rawValue)
        return data
    }

    /// Called off the main actor. The shared web compiler serializes access
    /// to its one output path and returns an immutable copy of the bytes.
    func make(_ kind: Kind, model choice: Model?, format: ProjectExportModel.Format, site: URL?,
              sdk: URL? = nil) async throws -> Data {
        try Task.checkCancellation()
        guard kinds.contains(kind) else { throw ProjectExportError.changed }
        switch kind {
        case .sources:
            guard !hasUnsavedChanges else { throw ProjectExportError.changed }
            if let package { return try ProjectExport.sourceZIP(package) }
            guard let project else { throw ProjectExportError.empty }
            return try ProjectExport.sourceZIP(project)
        case .model:
            guard let choice else { throw ProjectExportError.empty }
            return try model(choice, format: format)
        case .soundtrack:
            return try ProjectExport.wave(stereo: OrbitExport.soundtrack(), sampleRate: OrbitExport.sampleRate)
        case .website, .apk, .android:
            let contents: [String: Data]
            var validate: (() throws -> Void)?
            if let site {
                let scoped = site.startAccessingSecurityScopedResource()
                defer { if scoped { site.stopAccessingSecurityScopedResource() } }
                contents = try ProjectExport.website(at: site)
            } else if let program = try savedProduct() {
                guard let runtime = AppleHost.webRunSite else { throw ProjectExportError.incompleteWebsite }
                let wasm = try ProjectCompiler.build(program)
                validate = program.validate
                contents = try ProjectExport.website(runtime: runtime, wasm: wasm)
            } else {
                let input = try appSource()
                let owner = package == nil ? runID : runID + ":" + product + ":" + (appFiles.first ?? "")
                let build = try await ProjectBuilds.shared.webExport(project: owner, source: input.webSource())
                try Task.checkCancellation()
                try input.validate()
                validate = input.validate
                contents = try ProjectExport.website(runtime: build.runtime, wasm: build.wasm)
            }
            let data: Data
            if kind == .apk {
                guard let sdk else { throw ProjectExportError.unsafePath }
                let roots = [package?.root, project?.root, site].compactMap { $0 }
                data = try ProjectExportAndroid.build(site: contents, job: self, sdk: sdk, excluding: roots)
            } else if kind == .android {
                data = try ProjectExport.zip(androidProject(site: contents))
            } else {
                data = try ProjectExport.zip(contents)
            }
            try validate?()
            return data
        case .macProject, .iosProject, .ipa, .dmg:
            if let program = try savedProduct() {
                let data = try ProjectExportApple.build(program: program, name: name, iphone: kind == .ipa)
                try program.validate()
                return data
            }
            let input = try appSource()
            if kind == .macProject || kind == .iosProject {
                let platform = kind == .iosProject ? "ios" : "macos"
                return try ProjectExport.zip(appleProject(source: input.appleSource, platform: platform))
            }
            let data = try ProjectExportApple.build(source: input.appleApplication(), name: name, iphone: kind == .ipa)
            try input.validate()
            return data
        }
    }
}
#endif
#endif
