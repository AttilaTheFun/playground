import ShakerGeometry
import Testing

@Test func nonUniformTransform() {
    let t = Transform(
        position: [4, 5, 6], rotation: Quaternion(axis: [0, 1, 0], radians: .pi / 3), scale: [3, 0.5, -2])
    let point: Vector3 = [0.5, 4, -2]
    #expect((t.localPoint(t.point(point)) - point).length < 0.00001)
    let n = t.normal([1, 1, 0])
    #expect(abs(dot(n, t.direction([1, -1, 0]))) < 0.00001)
}

private func expectSolid(_ mesh: Mesh, sourceLocation: SourceLocation = #_sourceLocation) {
    let report = mesh.inspect()
    #expect(report.closedAndOriented, "\(report)", sourceLocation: sourceLocation)
    #expect(report.signedVolume > 0, sourceLocation: sourceLocation)
    for i in stride(from: 0, to: mesh.indices.count, by: 3) {
        let a = mesh.vertices[Int(mesh.indices[i])]
        let b = mesh.vertices[Int(mesh.indices[i + 1])]
        let c = mesh.vertices[Int(mesh.indices[i + 2])]
        let area = cross(b.position - a.position, c.position - a.position)
        if dot(area, a.normal + b.normal + c.normal) <= 0 {
            Issue.record("Triangle \(i/3) disagrees with vertex normals", sourceLocation: sourceLocation)
            break
        }
    }
}

@Test func solidsAndSeams() throws {
    let box = try Mesh.box(size: [1, 2, 3])
    expectSolid(box)
    #expect(box.inspect().surfaceArea == 22)
    #expect(box.inspect().signedVolume == 6)
    expectSolid(try box.transformed(by: Transform(scale: [-1, 2, 3])))
    let bevel = try Mesh.box(size: [1, 2, 3], bevel: 0.12, steps: 4)
    expectSolid(bevel)
    #expect(bevel.bounds == box.bounds)
    let sphere = try Mesh.sphere(radius: 1)
    expectSolid(sphere)
    #expect(abs(sphere.inspect().signedVolume - 4 * Double.pi / 3) < 0.05)
    expectSolid(try Mesh.cylinder(radius: 1, height: 2))
    expectSolid(try Mesh.torus(radius: 2, tube: 0.5))
}

@Test func invalidInputs() {
    #expect(throws: MeshError.self) { try Mesh.box(size: [1, 1, 1], bevel: 0.7) }
    #expect(throws: MeshError.self) { try Mesh.lathe(profile: [[1, 0], [1, 0]]) }
    #expect(throws: MeshError.self) { try Mesh.sphere(radius: .infinity) }
    #expect(throws: MeshError.self) { try Mesh.cylinder(radius: 1, height: 2, segments: Int.max) }
    #expect(throws: MeshError.self) { try Mesh(vertices: [], indices: [0, 1, 2]) }
}

@Test func concavePrism() throws {
    let profile: [Point2] = [[0, 0], [2, 0], [2, 1], [1, 1], [1, 2], [0, 2]]
    for contour in [profile, Array(profile.reversed())] {
        let mesh = try Mesh.extrude(contour, depth: 2)
        expectSolid(mesh)
        #expect(abs(mesh.inspect().signedVolume - 6) < 0.00001)
        #expect(mesh.triangleCount == 20)
    }
    #expect(throws: MeshError.invalidPolygon) {
        try Mesh.extrude([[0, 0], [1, 1], [0, 1], [2, 0]], depth: 1)
    }
}

@Test func splineSweep() throws {
    let controls: [Vector3] = [[0, 0, 0], [0, 1, 0], [1, 2, 0], [1, 2, 1]]
    let path = try Mesh.spline(controls, steps: 6)
    for i in controls.indices { #expect(path[i * 6] == controls[i]) }
    expectSolid(try Mesh.tube(path: path, radius: 0.02))
    let uncapped = try Mesh.tube(path: path, radius: 0.02, capped: false)
    #expect(uncapped.inspect().boundaryEdges == 24)
    #expect(throws: MeshError.invalidProfile) { try Mesh.tube(path: [.zero, .zero], radius: 1) }
}

@Test func loopSubdivision() throws {
    let box = try Mesh.box(size: [1, 1, 1])
    let smooth = try box.subdivided(levels: 2)
    expectSolid(smooth)
    #expect(smooth.triangleCount == 12 * 16)
    #expect(smooth.bounds.size.x < 1)
    #expect(try smooth == box.subdivided(levels: 2))
    let pipe = try Mesh.tube(path: [.zero, [0, 2, 0]], radius: 0.5, sides: 8, capped: false)
    #expect(try pipe.subdivided().inspect().boundaryEdges == 32)
    #expect(throws: MeshError.budgetExceeded) { try box.subdivided(levels: Int.max) }
}

@Test func weldedSuperellipsoid() throws {
    let size = Vector3(1.25, 0.18, 0.82)
    for exponent: Float in [2, 4, 12] {
        let mesh = try Mesh.superellipsoid(size: size, exponent: exponent)
        let report = mesh.inspect()
        #expect(report.closedAndOriented)
        #expect(report.signedVolume > 0)
        #expect(mesh.bounds.size == size)
        #expect(mesh.vertices.allSatisfy { dot($0.position, $0.normal) > 0 })
    }
    #expect(throws: MeshError.self) { try Mesh.superellipsoid(size: size, steps: 3) }
}

@Test func closedTubeTransportsTheSeam() throws {
    let path: [Vector3] = [[1, 0, 0], [0.3, 0.5, 1], [-1, 0, 0.5], [-0.2, -0.6, -1], [1, 0, 0]]
    let tube = try Mesh.tube(path: path, radius: 0.038, sides: 8)
    #expect(tube.inspect().closedAndOriented)
    #expect(tube.triangleCount == 64)
    for j in 0...8 {
        let a = tube.vertices[j]
        let b = tube.vertices[36 + j]
        #expect(a.position == b.position && a.normal == b.normal)
        #expect(a.uv.y == 0 && b.uv.y == 1)
    }
}

@Test func involuteWheels() throws {
    for teeth in [12, 17, 24, 36, 42, 80, 512] {
        let wheel = SpurGear(teeth: teeth, module: 0.00032, boreRadius: 0.001, thickness: 0.0004)
        let mesh = try wheel.mesh()
        expectSolid(mesh)
        let radii = mesh.vertices.map { Vector3($0.position.x, $0.position.y, 0).length }
        #expect(abs(try #require(radii.min()) - wheel.boreRadius) < 1e-7)
        #expect(abs(try #require(radii.max()) - wheel.outsideRadius) < 1e-7)
    }
    #expect(throws: MeshError.invalidDimensions) {
        try SpurGear(teeth: 24, module: 1, boreRadius: 11, thickness: 1).mesh()
    }
}
