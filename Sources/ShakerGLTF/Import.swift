import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

// Deliberately separate from the writer. Validate offsets before creating
// views and never follow a URI or allocate from an unchecked accessor count.
private struct Model: Decodable {
    struct Asset: Decodable { let version: String }
    struct Group: Decodable { let nodes: [Int]? }
    struct Object: Decodable {
        let name: String?
        let children: [Int]?
        let mesh, skin: Int?
        let translation, rotation, scale, matrix: [Float]?
    }
    struct Geometry: Decodable { let primitives: [Primitive] }
    struct Primitive: Decodable {
        let attributes: [String: Int]
        let indices, material, mode: Int?
        let targets: [[String: Int]]?
    }
    struct Buffer: Decodable { let byteLength: Int; let uri: String? }
    struct Slice: Decodable {
        let buffer, byteLength: Int
        let byteOffset, byteStride: Int?
    }
    struct ArrayInfo: Decodable {
        let bufferView, byteOffset: Int?
        let componentType, count: Int
        let type: String
        struct Sparse: Decodable {}
        let sparse: Sparse?
    }
    struct Finish: Decodable {
        struct PBR: Decodable {
            let baseColorFactor: [Float]?
            let metallicFactor, roughnessFactor: Float?
        }
        let name: String?
        let pbrMetallicRoughness: PBR?
        let emissiveFactor: [Float]?
    }

    let asset: Asset
    let buffers: [Buffer]
    let bufferViews: [Slice]
    let accessors: [ArrayInfo]
    let meshes: [Geometry]
    let nodes: [Object]
    let scene: Int?
    let scenes: [Group]
    let materials: [Finish]?
    let extensionsRequired: [String]?
}

private extension Array {
    func checked(_ index: Int) throws -> Element {
        guard indices.contains(index) else { throw ModelReadError.invalid }
        return self[index]
    }
}

private struct Stream {
    let offset, stride, count, size: Int

    init(_ id: Int, model: Model, components: Int) throws {
        let item = try model.accessors.checked(id)
        guard item.sparse == nil, let view = item.bufferView else { throw ModelReadError.unsupported }
        let slice = try model.bufferViews.checked(view)
        let type = item.componentType
        if components == 1 {
            guard item.type == "SCALAR", [5121, 5123, 5125].contains(type) else { throw ModelReadError.unsupported }
            size = type == 5121 ? 1 : type == 5123 ? 2 : 4
        } else {
            guard item.type == "VEC\(components)", type == 5126 else { throw ModelReadError.unsupported }
            size = 4
        }
        let start = slice.byteOffset ?? 0, extra = item.byteOffset ?? 0
        let limit = model.buffers[0].byteLength
        let width = components * size
        count = item.count
        stride = slice.byteStride ?? width
        guard slice.buffer == 0, start >= 0, start <= limit, slice.byteLength >= width,
              slice.byteLength <= limit - start, extra >= 0, extra <= slice.byteLength - width,
              stride >= width, stride <= 252, stride % size == 0,
              count > 0, count <= 750_000, count - 1 <= (slice.byteLength - extra - width) / stride
        else { throw ModelReadError.invalid }
        offset = start + extra
    }
}

private struct Reader {
    let model: Model
    let bytes: UnsafeRawBufferPointer
    var seen = Set<Int>()
    var remainingIndices = 750_000
    var remainingVertices = 750_000

    func float(_ i: Int) -> Float {
        Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: UInt32.self)))
    }

    func vector(_ stream: Stream, _ i: Int) -> Vector3 {
        let p = stream.offset + i * stream.stride
        return [float(p), float(p + 4), float(p + 8)]
    }

    func index(_ stream: Stream, _ i: Int) -> UInt32 {
        let p = stream.offset + i * stream.stride
        switch stream.size {
        case 1: return UInt32(bytes[p])
        case 2: return UInt32(UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: p, as: UInt16.self)))
        default: return UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: p, as: UInt32.self))
        }
    }

    func paint(_ id: Int?) throws -> Material {
        guard let id else { return Material("Default", .one, metallic: 1, roughness: 1) }
        let value = try (model.materials ?? []).checked(id)
        let pbr = value.pbrMetallicRoughness
        let rgba = pbr?.baseColorFactor ?? [1,1,1,1]
        let e = value.emissiveFactor ?? [0,0,0]
        guard rgba.count == 4, e.count == 3 else { throw ModelReadError.invalid }
        let finish = Material(value.name ?? "Surface", [rgba[0],rgba[1],rgba[2]],
                              metallic: pbr?.metallicFactor ?? 1, roughness: pbr?.roughnessFactor ?? 1,
                              emission: [e[0],e[1],e[2]], opacity: rgba[3])
        guard finish.isValid else { throw ModelReadError.invalid }
        return finish
    }

    mutating func primitive(_ value: Model.Primitive, id: String) throws -> Node {
        guard value.mode ?? 4 == 4, value.targets == nil, let p = value.attributes["POSITION"] else {
            throw ModelReadError.unsupported
        }
        let positions = try Stream(p, model: model, components: 3)
        let normals = try value.attributes["NORMAL"].map { try Stream($0, model: model, components: 3) }
        let uv = try value.attributes["TEXCOORD_0"].map { try Stream($0, model: model, components: 2) }
        let indices = try value.indices.map { try Stream($0, model: model, components: 1) }
        let count = indices?.count ?? positions.count
        guard count.isMultiple(of: 3), normals?.count ?? positions.count == positions.count,
              uv?.count ?? positions.count == positions.count else { throw ModelReadError.invalid }
        remainingIndices -= count
        remainingVertices -= positions.count
        guard remainingIndices >= 0, remainingVertices >= 0 else { throw ModelReadError.budget }
        var points = [Vertex]()
        for i in 0..<positions.count {
            let position = vector(positions, i)
            let normal = normals.map { vector($0, i) } ?? .zero
            let texture: Point2 = uv.map {
                let pos = $0.offset + $0.stride * i
                return [float(pos), float(pos + 4)]
            } ?? .zero
            guard position.finite, normal.finite, texture.x.isFinite, texture.y.isFinite else {
                throw ModelReadError.invalid
            }
            points.append(Vertex(position, normal: normal.normalized(), uv: texture))
        }
        var faces = [UInt32]()
        for i in 0..<count {
            let ix = indices.map { index($0, i) } ?? UInt32(i)
            guard ix < points.count else { throw ModelReadError.invalid }
            faces.append(ix)
        }
        if normals == nil {
            for i in stride(from: 0, to: count, by: 3) {
                let a = Int(faces[i]), b = Int(faces[i+1]), c = Int(faces[i+2])
                let n = cross(points[b].position - points[a].position, points[c].position - points[a].position)
                for j in [a,b,c] { points[j].normal += n }
            }
            for i in points.indices { points[i].normal = points[i].normal.normalized(or: [0,1,0]) }
        }
        let triangles = try TriangleData(Mesh(vertices: points, indices: faces))
        return try Node(id, geometry: .triangles(triangles), material: paint(value.material))
    }

    mutating func node(_ id: Int, depth: Int) throws -> Node? {
        guard depth <= 96, seen.count < 8192, seen.insert(id).inserted else { throw ModelReadError.invalid }
        let object = try model.nodes.checked(id)
        guard object.skin == nil else { throw ModelReadError.unsupported }
        var node = Node("node-\(id)", name: object.name ?? "Object \(id)")
        if let mesh = object.mesh {
            let parts = try model.meshes.checked(mesh).primitives
            for (i, part) in parts.enumerated() {
                let child = try primitive(part, id: "part-\(i)")
                if parts.count == 1 {
                    node.geometry = child.geometry
                    node.material = child.material
                } else { node.children.append(child) }
            }
        }
        for index in object.children ?? [] {
            if let child = try self.node(index, depth: depth + 1) { node.children.append(child) }
        }
        guard node.geometry != nil || !node.children.isEmpty else { return nil }
        guard object.matrix == nil else { throw ModelReadError.unsupported }
        let t = object.translation ?? [0,0,0], q = object.rotation ?? [0,0,0,1], s = object.scale ?? [1,1,1]
        guard t.count == 3, q.count == 4, s.count == 3 else { throw ModelReadError.invalid }
        let axis = Vector3(q[0],q[1],q[2])
        guard abs(axis.lengthSquared + q[3]*q[3] - 1) < 0.001 else { throw ModelReadError.invalid }
        let rotation = Quaternion(axis: axis, radians: 2 * atan2(axis.length, q[3]))
        node.transform = Transform(position: [t[0],t[1],t[2]], rotation: rotation, scale: [s[0],s[1],s[2]])
        guard node.transform.invertible else { throw ModelReadError.invalid }
        return node
    }
}

extension ModelFile {
    /// Static triangle meshes from a GLB 2.0 default scene. Uses base PBR
    /// factors. No animation, textures, camera or light is loaded.
    public static func glb(_ data: Data) throws -> Node {
        guard data.count <= 64 * 1024 * 1024 else { throw ModelReadError.budget }
        return try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Node in
            func word(_ i: Int) -> UInt32 {
                UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: i, as: UInt32.self))
            }
            guard raw.count >= 28, word(0) == 0x46546c67, word(4) == 2, word(8) == raw.count,
                  word(16) == 0x4e4f534a, word(12) <= raw.count - 28, word(12) % 4 == 0
            else { throw ModelReadError.invalid }
            let start = 20 + Int(word(12))
            guard word(start + 4) == 0x004e4942, word(start) == raw.count - start - 8 else {
                throw ModelReadError.invalid
            }
            let model = try JSONDecoder().decode(Model.self, from: Data(raw[20..<start]))
            let binary = UnsafeRawBufferPointer(rebasing: raw[(start + 8)...])
            guard model.asset.version == "2.0", model.buffers.count == 1, model.buffers[0].uri == nil,
                  model.buffers[0].byteLength > 0, model.buffers[0].byteLength <= binary.count,
                  (model.extensionsRequired ?? []).isEmpty else { throw ModelReadError.unsupported }
            let scene = try model.scenes.checked(model.scene ?? 0)
            var reader = Reader(model: model, bytes: binary)
            var root = Node("model", name: "GLB model")
            for id in scene.nodes ?? [] {
                if let node = try reader.node(id, depth: 0) { root.children.append(node) }
            }
            guard !root.children.isEmpty else { throw ModelReadError.invalid }
            return root
        }
    }
}
