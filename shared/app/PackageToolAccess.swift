#if canImport(ShakerEditor) && canImport(ShakerMedia) && (os(WASI) || canImport(ShakerToolRunner))
import Foundation
import ShakerEditorDescription
import SwiftUI
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif

/// A view of the registrations, scoped to one open document. Discovery
/// reads no Wasm. A preview checks its grant again before committing.
struct PackageToolAccess: Sendable {
    let revision: UUID
    let entries: [ToolCatalog.Entry]
    let load: @MainActor @Sendable (ToolCatalog.Entry, ToolModule?) async throws -> ToolModule

    @MainActor func read(_ entry: ToolCatalog.Entry) async throws -> ToolModule {
        try await load(entry, nil)
    }

    @MainActor func approved(_ module: ToolModule) async throws {
        let fresh = try await load(module.entry, module)
        try Task.checkCancellation()
        guard fresh.data == module.data else { throw ToolModule.Failure.changed }
    }
}

private enum PackageToolKey: EnvironmentKey {
    static let defaultValue: PackageToolAccess? = nil
}

extension EnvironmentValues {
    var packageTools: PackageToolAccess? {
        get { self[PackageToolKey.self] }
        set { self[PackageToolKey.self] = newValue }
    }
}

#if os(WASI)
extension BrowserFolder {
    @MainActor var packageTools: PackageToolAccess? {
        guard let content, let target = inspecting else { return nil }
        let available = ToolCatalog(configuration: content.configuration, resourcePaths: Set(paths))
        let entries = available.entries.filter(\.isPortable)
        guard !entries.isEmpty else { return nil }
        let token = guestOpening, original = revision
        // Another tab can change the registration, recipe or resource without
        // touching this folder's in-memory revision. Read all reviewed bytes
        // with the module in one transaction. Only the module leaves here.
        let expected = content.files.merging(content.resources.map { ($0.slot, $0.encoded) }) { first, _ in first }
        return PackageToolAccess(revision: original, entries: entries) { [weak self] entry, reviewed in
            guard let self, self.guestOpening == token, self.revision == original,
                  self.inspecting == target, self.saved, !self.writingContent,
                  entries.contains(entry), let path = entry.artifactPath,
                  let slot = self.paths.firstIndex(where: { $0.utf8.elementsEqual(path.utf8) })
            else { throw ToolModule.Failure.changed }
            let module: ToolModule
            if let reviewed {
                // Compare in the picker so the full module does not travel
                // back through a JSON string on every preview and apply.
                let snapshot = try JSONEncoder().encode(expected)
                guard let host = BrowserProjectHost.service, let index = Int32(exactly: slot),
                      expected.keys.allSatisfy(self.paths.indices.contains),
                      try await host.verifyTool(folder: self.id, slot: index,
                                                snapshot: String(decoding: snapshot, as: UTF8.self),
                                                module: Array(reviewed.data)) else { throw ToolModule.Failure.changed }
                module = reviewed
            } else {
                let slots = expected.keys.sorted()
                let files = try await self.read([slot] + slots)
                try Task.checkCancellation()
                guard zip(slots, files.dropFirst()).allSatisfy({ expected[$0.0]?.utf8.elementsEqual($0.1.utf8) == true }),
                      let encoded = files.first, encoded.utf8.count <= ((ToolModule.limit + 2) / 3) * 4,
                      let data = Data(base64Encoded: encoded) else { throw ToolModule.Failure.changed }
                module = try ToolModule(entry: entry, data: data)
            }
            try Task.checkCancellation()
            guard self.guestOpening == token, self.revision == original, self.saved,
                  self.inspecting == target, !self.writingContent, self.paths.indices.contains(slot),
                  self.paths[slot].utf8.elementsEqual(path.utf8) else { throw ToolModule.Failure.changed }
            return module
        }
    }
}
#else
extension CreativeSession {
    @MainActor var packageTools: PackageToolAccess? {
        guard let package, let content, let selection, let item,
              let source = content.sources[item.path], let recipe,
              recipe.resourcePaths == (originalMedia?.paths ?? []) else { return nil }
        let resources = package.inventory.flatMap { $0.omission == nil ? $0.resourcePaths : nil } ?? []
        let available = ToolCatalog(configuration: content.configuration, resourcePaths: Set(resources))
        let entries = available.entries.filter(\.isPortable)
        guard !entries.isEmpty else { return nil }
        let token = guestReview, media = originalMedia
        return PackageToolAccess(revision: token, entries: entries) { [weak self] entry, _ in
            guard let self, self.guestReview == token, self.selection == selection, self.presented,
                  !self.savingAsset, entries.contains(entry) else { throw ToolModule.Failure.changed }
            let module = try await officeFileWork {
                let module = try entry.load(in: package)
                guard let file = try? package.open(item.path), file.draft.elementsEqual(source.utf8),
                      let registration = content.sources["Editor.swift"],
                      let manifest = try? package.open("Editor.swift"), manifest.draft.elementsEqual(registration.utf8)
                else { throw ToolModule.Failure.changed }
                do { try media?.check(in: package) }
                catch { throw ToolModule.Failure.changed }
                return module
            }
            try Task.checkCancellation()
            guard self.guestReview == token, self.selection == selection, self.presented, !self.savingAsset else {
                throw ToolModule.Failure.changed
            }
            return module
        }
    }
}
#endif
#endif
