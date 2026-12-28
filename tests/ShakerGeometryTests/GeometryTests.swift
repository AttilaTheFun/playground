import Testing
import ShakerGeometry

@Test func nonUniformTransform() {
    let t = Transform(position: [4,5,6], rotation: Quaternion(axis: [0,1,0], radians: .pi/3), scale: [3,0.5,-2])
    let point: Vector3 = [0.5, 4, -2]
    #expect((t.localPoint(t.point(point)) - point).length < 0.00001)
    let n = t.normal([1,1,0])
    #expect(abs(dot(n,t.direction([1,-1,0]))) < 0.00001)
}

private func expectSolid(_ mesh: Mesh, sourceLocation: SourceLocation = #_sourceLocation) {
    let report = mesh.inspect()
    #expect(report.closedAndOriented, "\(report)", sourceLocation: sourceLocation)
    #expect(report.signedVolume > 0, sourceLocation: sourceLocation)
    for i in stride(from: 0, to: mesh.indices.count, by: 3) {
        let a = mesh.vertices[Int(mesh.indices[i])]
        let b = mesh.vertices[Int(mesh.indices[i+1])]
        let c = mesh.vertices[Int(mesh.indices[i+2])]
        let area = cross(b.position-a.position,c.position-a.position)
        if dot(area,a.normal+b.normal+c.normal) <= 0 {
            Issue.record("Triangle \(i/3) disagrees with vertex normals",sourceLocation:sourceLocation)
            break
        }
    }
}

@Test func solidsAndSeams() throws {
    let box = try Mesh.box(size: [1,2,3])
    expectSolid(box)
    #expect(box.inspect().surfaceArea == 22)
    #expect(box.inspect().signedVolume == 6)
    expectSolid(try box.transformed(by: Transform(scale: [-1,2,3])))
    let bevel = try Mesh.box(size: [1,2,3], bevel: 0.12, steps: 4)
    expectSolid(bevel)
    #expect(bevel.bounds == box.bounds)
    let sphere = try Mesh.sphere(radius: 1)
    expectSolid(sphere)
    #expect(abs(sphere.inspect().signedVolume - 4 * Double.pi / 3) < 0.05)
    expectSolid(try Mesh.cylinder(radius: 1, height: 2))
    expectSolid(try Mesh.torus(radius: 2,tube: 0.5))
}

@Test func invalidInputs() {
    #expect(throws: MeshError.self) { try Mesh.box(size: [1,1,1],bevel: 0.7) }
    #expect(throws: MeshError.self) { try Mesh.lathe(profile: [[1,0],[1,0]]) }
    #expect(throws: MeshError.self) { try Mesh.sphere(radius: .infinity) }
    #expect(throws: MeshError.self) { try Mesh.cylinder(radius: 1,height: 2,segments: Int.max) }
    #expect(throws: MeshError.self) { try Mesh(vertices: [],indices: [0,1,2]) }
}
