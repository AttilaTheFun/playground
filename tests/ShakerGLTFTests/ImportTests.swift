import Foundation
import ShakerGLTF
import ShakerGeometry
import ShakerScene
import Testing

@Test func roundTripModel() throws {
    let scene = Scene("Geometry") {
        Node("case") {
            Node("crown", geometry: .sphere(radius: 0.1), material: .brass).positioned([0, 1, 0])
        }
    }
    let data = try GLTF.binary(scene)
    let model = try ModelFile.glb(data)
    let child = try #require(model.children.first?.children.first)
    #expect(child.transform.position == [0,1,0])
    #expect(try child.mesh()?.triangleCount == scene.node(at: "case/crown")?.mesh()?.triangleCount)
    let encoded = try JSONEncoder().encode(model)
    let decoded = try JSONDecoder().decode(Node.self, from: encoded)
    #expect(decoded == model)
    #expect(try decoded.children[0].children[0].mesh() == child.mesh())
    #expect(throws: (any Error).self) { try ModelFile.glb(data.dropLast()) }
    // The exporter writes positions, normals and UVs as consecutive streams.
    let jsonBytes = data.withUnsafeBytes { raw in
        Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 12, as: UInt32.self)))
    }
    let vertices = try #require(child.mesh()?.vertices.count)
    for streamOffset in [0, 12 * vertices, 24 * vertices] {
        var corrupt = data
        let start = 28 + jsonBytes + streamOffset
        corrupt.replaceSubrange(start..<(start + 4), with: [0, 0, 192, 127])
        #expect(throws: ModelReadError.self) { try ModelFile.glb(corrupt) }
    }
    var bad = data
    bad.replaceSubrange(12..<16, with: [255,255,255,255])
    #expect(throws: (any Error).self) { try ModelFile.glb(bad) }
}

@Test func binaryAndASCIISTL() throws {
    let source = """
    solid example
      facet normal 0 0 1
        outer loop
          vertex 0 0 0
          vertex 1000 0 0
          vertex 0 1000 0
        endloop
      endfacet
    endsolid example
    """
    let a = try ModelFile.stl(Data(source.utf8))
    var binary = Data("solid binary".utf8)
    binary.append(Data(repeating: 0, count: 80 - binary.count))
    binary.append(contentsOf: [1,0,0,0])
    for f: Float in [0,0,1, 0,0,0, 1000,0,0, 0,1000,0] {
        withUnsafeBytes(of: f.bitPattern.littleEndian) { binary.append(contentsOf: $0) }
    }
    binary.append(contentsOf: [0,0])
    var mixed = binary
    mixed[80] = 2
    mixed.append(Data(repeating: 0, count: 50))
    let nan: [UInt8] = [0, 0, 192, 127]
    mixed.replaceSubrange(84..<88, with: nan)
    mixed.replaceSubrange(134..<138, with: nan)
    let result = try ModelFile.readSTL(mixed)
    mixed.replaceSubrange(96..<100, with: nan)
    #expect(throws: ModelReadError.self) { try ModelFile.readSTL(mixed) }
    #expect(result.skipped == 1)
    #expect(try result.model.mesh() == a.mesh())
    let flat = source.replacingOccurrences(of: "1000", with: "0")
    #expect(throws: ModelReadError.self) { try ModelFile.stl(Data(flat.utf8)) }
    let text = (flat + "\n" + source).replacingOccurrences(of: "normal 0 0 1", with: "normal nan nan nan")
    let both = try ModelFile.readSTL(Data(text.utf8))
    #expect(both.skipped == 1)
    #expect(try both.model.mesh()?.triangleCount == 1)
    let b = try ModelFile.stl(binary)
    #expect(try a.mesh() == b.mesh())
    #expect(try a.mesh()?.vertices.last?.position == [0,1,0])
    #expect(throws: (any Error).self) { try ModelFile.stl(binary.dropLast()) }
    #expect(throws: (any Error).self) {
        try ModelFile.stl(Data(source.replacingOccurrences(of: "1000", with: "nan").utf8))
    }
}
