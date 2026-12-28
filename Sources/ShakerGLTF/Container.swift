import Foundation
import ShakerGeometry

public enum GLTFError: Error, Equatable, Sendable {
    case unsupportedTrack(String)
    case inconsistentInterpolation(String)
    case hiddenTarget(String)
    case sizeLimit
    case invalidLight(String)
}

struct View: Encodable {
    let buffer = 0
    let byteOffset: Int
    let byteLength: Int
    let target: Int?
}

struct Accessor: Encodable {
    let bufferView: Int
    let componentType: Int
    let count: Int
    let type: String
    var min: [Float]?
    var max: [Float]?
}

struct Root: Encodable {
    let asset = ["generator": "Shaker", "version": "2.0"]
    let scene = 0
    var scenes: [SceneRecord]
    var nodes: [ObjectRecord]
    var cameras: [CameraRecord]?
    var meshes: [MeshRecord]?
    var materials: [MaterialRecord]?
    var accessors: [Accessor]?
    var bufferViews: [View]?
    var buffers: [[String: Int]]?
    var animations: [Animation]?
    var extensionsUsed: [String]?
    var extensions: [String: [String: [LightRecord]]]?
}

struct SceneRecord: Encodable {
    let name: String
    let nodes: [Int]
}

struct ObjectRecord: Encodable {
    var name: String
    var translation: [Float]?
    var rotation: [Float]?
    var scale: [Float]?
    var matrix: [Float]?
    var children: [Int]?
    var camera: Int?
    var mesh: Int?
    var extras: [String: String]?
    var extensions: [String: [String: Int]]?
}

struct CameraRecord: Encodable {
    let type = "perspective"
    let perspective: [String: Float]
}

struct LightRecord: Encodable {
    let type: String
    let color: [Float]
    let intensity: Float
}

struct Primitive: Encodable {
    let mode = 4
    var attributes: [String: Int]
    let indices: Int
    var material: Int?
}

struct MeshRecord: Encodable {
    let primitives: [Primitive]
}

struct PBR: Encodable {
    let baseColorFactor: [Float]
    let metallicFactor: Float
    let roughnessFactor: Float
}

struct MaterialRecord: Encodable {
    let name: String
    let pbrMetallicRoughness: PBR
    let emissiveFactor: [Float]
    let alphaMode: String
}

extension Vector3 {
    var triple: [Float] { [x, y, z] }
}

extension Quaternion {
    var xyzw: [Float] { [vector.x, vector.y, vector.z, scalar] }
}

extension Data {
    mutating func word(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}

/// All streams have 32-bit components. Neither SIMD padding nor the host's
/// byte order appears in the file.
struct Binary {
    var bytes = Data()
    var views: [View] = []
    var accessors: [Accessor] = []

    mutating func stream(
        _ type: String, count: Int, target: Int? = nil,
        min: [Float]? = nil, max: [Float]? = nil,
        fill: (inout Data) throws -> Void
    ) throws -> Int {
        let start = bytes.count
        try fill(&bytes)
        guard bytes.count <= 512 * 1024 * 1024 else { throw GLTFError.sizeLimit }
        let index = accessors.count
        let component = target == 34963 ? 5125 : 5126
        accessors.append(
            Accessor(
                bufferView: views.count, componentType: component,
                count: count, type: type, min: min, max: max))
        views.append(View(byteOffset: start, byteLength: bytes.count - start, target: target))
        return index
    }

    func wrapped(_ root: Root) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var json = try encoder.encode(root)
        while json.count % 4 != 0 { json.append(0x20) }
        let size = 20 + json.count + (bytes.isEmpty ? 0 : 8 + bytes.count)
        guard let length = UInt32(exactly: size) else { throw GLTFError.sizeLimit }
        var file = Data("glTF".utf8)
        file.word(2)
        file.word(length)
        file.word(UInt32(json.count))
        file.append(contentsOf: "JSON".utf8)
        file.append(json)
        if !bytes.isEmpty {
            file.word(UInt32(bytes.count))
            file.word(0x004e_4942)
            file.append(bytes)
        }
        return file
    }
}
