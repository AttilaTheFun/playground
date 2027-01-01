import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerScene
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif

/// Copy this file and StudioSourceStamp.swift into an authoring or test
/// target. The JSON carries source fingerprints and a read-only pose.
public enum StudioCompanion {
    private struct Instance: Encodable {
        var path: String
        var geometry: Int
        var material: Int
        var poses: [Int]
    }

    private struct Context: Encodable {
        var instances = [Instance]()
        var geometries = [String]()
        var materials = [String]()
        var anchorMaterials = [String: Int]()
        var transforms = [String]()
    }

    private struct Capture: Encodable {
        let version = 2
        let resource: String
        let modelPath: String
        let inventory: [String: StudioSourceStamp]
        let anchors: [String: String]
        let context: Context
    }

    /// Use local coordinates of the supplied assembly. The editable group
    /// must either be the assembly itself or an untransformed direct child.
    /// Only explicitly named branches are included as read-only geometry.
    public static func capture(_ assembly: Node, editableRoot: String? = nil, including names: [String],
                               resource: String, modelPath: String, sources: [String: String]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var context = Context()
        var geometryIndex = [Geometry: Int]()
        var materialIndex = [Material: Int]()
        var transformIndex = [Transform: Int]()
        var anchors = [String: String]()
        var budget = 512 * 1024
        func index<T: Encodable & Hashable>(_ value: T, _ byValue: inout [T: Int],
                                            _ values: inout [String], limit: Int) throws -> Int {
            if let i = byValue[value] { return i }
            let encoded = try encoder.encode(value)
            budget -= encoded.count
            guard budget >= 0, values.count < limit else { throw SceneError.budgetExceeded }
            let i = values.count
            byValue[value] = i
            values.append(String(decoding: encoded, as: UTF8.self))
            return i
        }
        func visit(_ node: Node, prefix: String, parents: [Int], depth: Int) throws {
            if node.hidden { return }
            guard depth <= 12, context.instances.count < 1024, node.subdivision == 0
            else { throw SceneError.budgetExceeded }
            let path = prefix + node.id
            var poses = parents
            if node.transform != .identity {
                poses.append(try index(node.transform, &transformIndex, &context.transforms, limit: 2048))
            }
            if let geometry = node.geometry {
                let shape = try index(geometry, &geometryIndex, &context.geometries, limit: 512)
                let material = try index(node.material, &materialIndex, &context.materials, limit: 256)
                context.instances.append(Instance(path: path, geometry: shape, material: material, poses: poses))
            }
            for child in node.children { try visit(child, prefix: path + "/", parents: poses, depth: depth + 1) }
        }
        func child(_ name: String) throws -> Node {
            let matches = assembly.children.filter { $0.id == name }
            guard matches.count == 1, let match = matches.first else { throw SceneError.missingNode(name) }
            return match
        }
        let target = try editableRoot.map(child) ?? assembly
        guard editableRoot == nil || target.transform == .identity,
              Set(names).count == names.count, !names.isEmpty else { throw SceneError.invalidDocument }
        for node in target.children where editableRoot != nil || !names.contains(node.id) {
            let type: String
            switch node.geometry {
            case .vase: type = "vase"
            case .box: type = "box"
            case .torus: type = "torus"
            case .sphere: type = "sphere"
            case .cylinder: type = "cylinder"
            default: continue
            }
            guard anchors[node.id] == nil else { throw SceneError.duplicateID(node.id) }
            anchors[node.id] = type
            context.anchorMaterials[node.id] = try index(node.material, &materialIndex, &context.materials, limit: 256)
        }
        for name in names {
            guard name != editableRoot else { throw SceneError.invalidNode(name) }
            try visit(child(name), prefix: "", parents: [], depth: 1)
        }
        guard sources[modelPath] != nil else { throw SceneError.invalidDocument }
        let stamps = sources.map { ($0.key, StudioSourceStamp($0.value, model: $0.key == modelPath)) }
        let data = try encoder.encode(Capture(resource: resource, modelPath: modelPath,
                                              inventory: Dictionary(uniqueKeysWithValues: stamps),
                                              anchors: anchors, context: context))
        guard !anchors.isEmpty, !context.instances.isEmpty, data.count <= 512 * 1024
        else { throw SceneError.budgetExceeded }
        return data
    }
}
