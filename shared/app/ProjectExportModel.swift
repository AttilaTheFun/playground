#if (os(macOS) || os(Linux)) && canImport(Orbit) && canImport(ShakerGLTF) && canImport(ShakerDocument)
import Foundation
import Orbit
import ShakerDocument
import ShakerGeometry
import ShakerGLTF
import ShakerMaterials
import ShakerRendering
import ShakerScene

enum ProjectExportModel {
    enum Format: String, CaseIterable, Sendable { case glb, obj, stl }

    /// Preserve the suit's enamel colors as real materials in glTF.
    static func courier() throws -> Document {
        let source = OrbitExport.courier()
        guard !source.isEmpty, source.count.isMultiple(of: 9) else { throw ModelReadError.invalid }
        var palette: [SIMD4<Float>: Int] = [:]
        var materials = [Material]()
        var parts = [[Vertex]]()
        func xyz(_ i: Int) -> Vector3 { [source[i].x, source[i].y, source[i].z] }
        func linear(_ component: Float) -> Float {
            component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        for start in stride(from: 0, to: source.count, by: 9) {
            let tint = source[start + 2]
            let index = palette[tint] ?? parts.count
            if index == parts.count {
                palette[tint] = index
                let rgb = Vector3(linear(tint.x), linear(tint.y), linear(tint.z))
                materials.append(Material("Enamel \(index + 1)", rgb, roughness: 0.46, emission: rgb * tint.w))
                parts.append([])
            }
            let outward = cross(xyz(start + 3) - xyz(start), xyz(start + 6) - xyz(start))
            let flip = dot(outward, xyz(start + 1) + xyz(start + 4) + xyz(start + 7)) < 0
            for offset in flip ? [0, 6, 3] : [0, 3, 6] {
                let i = start + offset
                parts[index].append(Vertex(xyz(i), normal: xyz(i + 1).normalized()))
            }
        }
        let nodes = try parts.indices.map { i in
            let vertices = parts[i]
            let mesh = try Mesh(vertices: vertices, indices: vertices.indices.map { UInt32($0) })
            return try Node("enamel\(i)", geometry: .triangles(TriangleData(mesh)), material: materials[i])
        }
        return Document(Scene("Orbit Courier") { nodes })
    }

    static func model(data: Data, extension ext: String) throws -> Document {
        switch ext.lowercased() {
        case "shaker": return try Document.read(data)
        case "glb":
            let node = try ModelFile.glb(data)
            return Document(Scene("Model") { node })
        case "stl":
            let node = try ModelFile.stl(data)
            return Document(Scene("Model") { node })
        default: throw ModelReadError.unsupported
        }
    }

    static func encode(_ document: Document, as format: Format) throws -> Data {
        if format == .glb {
            guard try Frame(document.scene).triangleCount > 0 else { throw ModelReadError.invalid }
            return try GLTF.binary(document.scene, animation: document.animation, includeCamera: false)
        }
        let frame = try Frame(document.pose(at: 0))
        guard frame.triangleCount > 0 else { throw ModelReadError.invalid }
        guard frame.triangleCount <= 250_000 else { throw ModelReadError.budget }
        // OBJ and STL carry a static shape. Resolve the whole transform
        // chain, including nonuniform scales and mirrored parents.
        var output = Data()
        if format == .stl {
            output = Data(repeating: 0, count: 80)
            withUnsafeBytes(of: UInt32(frame.triangleCount).littleEndian) { output.append(contentsOf: $0) }
        } else {
            output.append(contentsOf: "# Shaker • metres • Y up\n".utf8)
        }
        func string(_ p: Vector3) -> String { "\(p.x) \(p.y) \(p.z)" }
        func binary(_ p: Vector3) throws {
            guard p.finite else { throw ModelReadError.invalid }
            for value in [p.x, p.y, p.z] {
                withUnsafeBytes(of: value.bitPattern.littleEndian) { output.append(contentsOf: $0) }
            }
        }
        var base = 1
        for (number, object) in frame.objects.enumerated() {
            try Task.checkCancellation()
            let mesh = object.mesh, basis = object.basis
            if format == .obj {
                output.append(contentsOf: "o Shape_\(number + 1)\n".utf8)
                for vertex in mesh.vertices {
                    let p = basis.point(vertex.position), n = basis.normal(vertex.normal)
                    guard p.finite, n.finite else { throw ModelReadError.invalid }
                    output.append(contentsOf: "v \(string(p))\nvn \(string(n))\n".utf8)
                }
            }
            let mirrored = basis.determinant < 0
            for i in stride(from: 0, to: mesh.indices.count, by: 3) {
                if i.isMultiple(of: 3072) { try Task.checkCancellation() }
                let a = Int(mesh.indices[i]), b = Int(mesh.indices[i + (mirrored ? 2 : 1)])
                let c = Int(mesh.indices[i + (mirrored ? 1 : 2)])
                if format == .obj {
                    let x = base + a, y = base + b, z = base + c
                    output.append(contentsOf: "f \(x)//\(x) \(y)//\(y) \(z)//\(z)\n".utf8)
                } else {
                    let p = basis.point(mesh.vertices[a].position)
                    let q = basis.point(mesh.vertices[b].position)
                    let r = basis.point(mesh.vertices[c].position)
                    try binary(cross(q - p, r - p).normalized())
                    try binary(p * 1_000)
                    try binary(q * 1_000)
                    try binary(r * 1_000)
                    output.append(contentsOf: [0, 0])
                }
            }
            base += mesh.vertices.count
        }
        return output
    }
}
#endif
