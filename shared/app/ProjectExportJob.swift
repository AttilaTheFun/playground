#if os(macOS) && canImport(ShakerWorkspace) && canImport(Orbit) && canImport(ShakerGLTF) && canImport(ShakerDocument)
import Foundation
import Orbit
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

    var name: String {
        let raw = package?.summary?.name ?? package?.root.lastPathComponent
            ?? project?.file.deletingPathExtension().lastPathComponent ?? "App"
        let clean = String(raw.filter { $0.isLetter || $0.isNumber || " -_".contains($0) }.prefix(48))
            .trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "App" : clean
    }

    var orbit: Bool {
        guard let package, product.isEmpty || product == "Orbit",
              let summary = package.summary, summary.executableTargets["Orbit"] != nil else { return false }
        return package.paths.contains("Orbit/Abilities/Gravity.swift")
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
    var entry: String? {
        ProjectExportInput.entry(package: package, project: project, product: product,
                                 hasUnsavedChanges: hasUnsavedChanges)
    }

    var kinds: [Kind] {
        var list: [Kind] = [.sources]
        if !models.isEmpty { list.append(.model) }
        if orbit { list.append(.soundtrack) }
        if entry != nil { list += [.website, .dmg, .ipa, .apk, .macProject, .iosProject, .android] }
        else if package != nil { list += [.website, .apk, .android] }
        return list
    }

    private func appSource() throws -> ProjectExportInput {
        try ProjectExportInput(package: package, project: project, product: product,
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
            var built: ProjectExportInput?
            if let site {
                let scoped = site.startAccessingSecurityScopedResource()
                defer { if scoped { site.stopAccessingSecurityScopedResource() } }
                contents = try ProjectExport.website(at: site)
            } else {
                let input = try appSource()
                let owner = package == nil ? runID : runID + ":" + product + ":" + (entry ?? "")
                let build = try await ProjectBuilds.shared.webExport(project: owner, source: input.webSource())
                try Task.checkCancellation()
                try input.validate()
                built = input
                contents = try ProjectExport.website(runtime: build.runtime, wasm: build.wasm)
            }
            if kind == .apk {
                guard let sdk else { throw ProjectExportError.unsafePath }
                let roots = [package?.root, project?.root, site].compactMap { $0 }
                let data = try ProjectExportAndroid.build(site: contents, name: name, sdk: sdk, excluding: roots)
                try built?.validate()
                return data
            }
            if kind == .android {
                return try ProjectExport.zip(ProjectNative.android(site: contents, name: name))
            }
            return try ProjectExport.zip(contents)
        case .macProject, .iosProject, .ipa, .dmg:
            let input = try appSource()
            if kind == .macProject || kind == .iosProject {
                let platform = kind == .iosProject ? "ios" : "macos"
                return try ProjectExport.zip(ProjectNative.apple(source: input.appleSource, name: name, platform: platform))
            }
            let data = try ProjectExportApple.build(source: input.appleApplication(), name: name, iphone: kind == .ipa)
            try input.validate()
            return data
        }
    }
}
#endif
