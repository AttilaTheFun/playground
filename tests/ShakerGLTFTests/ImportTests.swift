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
    let b = try ModelFile.stl(binary)
    #expect(try a.mesh() == b.mesh())
    #expect(try a.mesh()?.vertices.last?.position == [0,1,0])
    #expect(throws: (any Error).self) { try ModelFile.stl(binary.dropLast()) }
    #expect(throws: (any Error).self) {
        try ModelFile.stl(Data(source.replacingOccurrences(of: "1000", with: "nan").utf8))
    }
}
