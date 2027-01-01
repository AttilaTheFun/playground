import Foundation

extension StudioDocument {
    public static let companionByteLimit = 512 * 1024

    public enum CompanionFailure: LocalizedError, Sendable {
        case stale, invalid
        public var errorDescription: String? {
            switch self {
            case .stale:
                "The saved Studio context no longer matches the Swift source. Regenerate it to show nearby objects."
            case .invalid:
                "The Studio context is malformed, unsupported or exceeds the preview budget."
            }
        }
    }

    private struct Capture: Decodable {
        let version: Int
        let resource: String
        let modelPath: String
        let inventory: [String: StudioSourceStamp]
        let anchors: [String: String]
        let context: Companion
    }

    /// Only the literal values of this editable assembly may differ from the
    /// saved source. A rename, new file, changed helper or ambiguous reference
    /// invalidates the entire read-only projection. Never use it for writes.
    public func loadingCompanion(_ data: Data, for declaration: EditorLocation,
                                 in sources: [String: String]) throws -> Self {
        guard data.count <= Self.companionByteLimit,
              let capture = try? JSONDecoder().decode(Capture.self, from: data), capture.version == 2,
              !capture.context.instances.isEmpty, capture.context.instances.count <= 1024,
              capture.context.geometries.count <= 512, capture.context.materials.count <= 256,
              capture.context.anchorMaterials.values.allSatisfy(capture.context.materials.indices.contains),
              capture.context.transforms.count <= 2048 else { throw CompanionFailure.invalid }
        var paths = Set<String>()
        for item in capture.context.instances {
            guard item.path.utf8.count <= 512, paths.insert(item.path).inserted,
                  capture.context.geometries.indices.contains(item.geometry),
                  capture.context.materials.indices.contains(item.material),
                  item.poses.count <= 12, item.poses.allSatisfy(capture.context.transforms.indices.contains)
            else { throw CompanionFailure.invalid }
        }
        let model = declaration.modelPath
        let components = model.split(separator: "/")
        guard components.count >= 3, capture.resource == declaration.companionPath,
              let snapshot, let text = sources[model], snapshot.utf8.elementsEqual(text.utf8),
              capture.modelPath == model, capture.inventory[declaration.path] != nil,
              Self.editorLocations(in: sources)[model]?[siteID] == declaration
        else { throw CompanionFailure.stale }
        let prefix = "Sources/" + components[1] + "/"
        let pathsInScope = Set(sources.keys.filter {
            ($0.hasPrefix(prefix) && $0.hasSuffix(".swift")) || $0 == declaration.path
        })
        guard pathsInScope == Set(capture.inventory.keys),
              Set(objects.compactMap(\.nodeID)).count == objects.count,
              objects.allSatisfy({ capture.anchors[$0.nodeID ?? ""] == $0.shape })
        else { throw CompanionFailure.stale }
        let ranges: [Range<Int>] = objects.flatMap(\.fields).compactMap {
            if case .literal(let range) = $0.destination { return range }
            return nil
        }
        for path in pathsInScope {
            guard let current = sources[path], let stamp = capture.inventory[path],
                  stamp.matches(current, allowing: path == model ? Set(ranges) : [])
            else { throw CompanionFailure.stale }
        }
        var updated = self
        updated.companion = capture.context
        return updated
    }
}
