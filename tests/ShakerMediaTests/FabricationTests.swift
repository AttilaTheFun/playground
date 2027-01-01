import Foundation
import ShakerMedia
import Testing

private let sample = [
    "width": "100.00", "height": "64.0", "thickness": "5.0",
    "cornerRadius": "8.0", "holeDiameter": "5.5", "holeInset": "10.0",
]

private func plate(_ changes: [String: String] = [:]) throws -> FabricationDesign {
    try #require(FabricationDesign(values: sample.merging(changes) { _, next in next }))
}

@Test func fabricationLiteralsAndClearances() throws {
    let part = try plate()
    #expect(part.values == sample)
    #expect(part.holeCenters == [[10, 10], [90, 10], [90, 54], [10, 54]])
    for dimension in FabricationDesign.Dimension.allCases {
        let field = "var \(dimension.rawValue): Double = \(part[dimension])"
        #expect(FabricationDesign.sampleDeclaration.contains(field))
    }
    for change in [
        ["width": "nan"], ["height": "1e999"], ["thickness": "0"], ["width": "401"],
        ["cornerRadius": "0.001"], ["cornerRadius": "32"], ["holeDiameter": "-1"],
        ["holeDiameter": "0.1"], ["holeInset": "31"], ["holeInset": "3"],
        // The bore clears the rectangular box but cuts the rounded edge.
        ["holeInset": "5", "cornerRadius": "15"], ["thickness": "read()"],
    ] {
        let invalid = sample.merging(change) { _, next in next }
        #expect(FabricationDesign(values: invalid) == nil)
        #expect(FabricationDesign.validationMessage(for: invalid) != nil)
    }
    #expect(FabricationDesign(values: [:]) == nil)
    let solid = try plate(["holeDiameter": "0", "cornerRadius": "0"])
    #expect(solid.volume == 32000)
    #expect(solid.holeCenters.isEmpty)
}

private typealias Vertex = SIMD3<Double>

private struct Edge: Hashable {
    let a, b: Vertex
}

@Test(arguments: [
    [:], ["cornerRadius": "0"], ["holeDiameter": "0"],
    ["holeDiameter": "0", "cornerRadius": "0"],
    ["width": "400", "height": "400", "cornerRadius": "0.1", "holeDiameter": "0.5", "thickness": "0.5"],
    ["width": "180", "height": "82", "cornerRadius": "40", "holeDiameter": "30", "holeInset": "24"],
    ["width": "20", "height": "20", "cornerRadius": "5", "holeDiameter": "8", "holeInset": "5"],
])
func fabricationSTLHasClosedOrientedSurfaces(_ changes: [String: String]) throws {
    let part = try plate(changes)
    let file = try #require(part.exports.first { $0.name.hasSuffix(".stl") })
    let bytes = Array(file.data)
    func word(_ offset: Int) -> UInt32 {
        var result: UInt32 = 0
        for i in 0..<4 { result |= UInt32(bytes[offset + i]) << (8 * i) }
        return result
    }
    func point(_ offset: Int) -> Vertex {
        func read(_ i: Int) -> Double { Double(Float(bitPattern: word(offset + i))) }
        return Vertex(read(0), read(4), read(8))
    }
    try #require(bytes.count >= 84)
    let count = Int(word(80))
    try #require(count > 0 && bytes.count == 84 + count * 50)
    var edges = Set<Edge>()
    var vertices = Set<Vertex>()
    var volume = 0.0
    var valid = true
    for offset in stride(from: 84, to: bytes.count, by: 50) {
        let normal = point(offset)
        let a = point(offset + 12), b = point(offset + 24), c = point(offset + 36)
        let u = b - a, v = c - a
        let n = Vertex(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
        let length = (n * n).sum().squareRoot()
        if !(length > 0 && abs((normal * n).sum() / length - 1) < 0.001) { valid = false }
        volume += (a * n).sum() / 6
        for edge in [Edge(a: a, b: b), Edge(a: b, b: c), Edge(a: c, b: a)] {
            if !edges.insert(edge).inserted { valid = false }
            vertices.insert(edge.a)
        }
    }
    #expect(valid)
    let closed = edges.allSatisfy { edges.contains(Edge(a: $0.b, b: $0.a)) }
    #expect(closed)
    #expect(vertices.count - edges.count / 2 + count == 2 - 2 * part.holeCenters.count)
    #expect(abs(volume - part.volume) < part.volume * 0.001)
    #expect(vertices.map(\.x).min() == 0 && vertices.map(\.x).max() == part[.width])
    #expect(vertices.map(\.y).min() == 0 && vertices.map(\.y).max() == part[.height])
    #expect(vertices.map(\.z).min() == 0 && vertices.map(\.z).max() == part[.thickness])
}

@Test func fabricationExportsFollowEditedDimensions() throws {
    let original = try plate().exports
    let edited = try plate(["width": "120.5", "holeDiameter": "6"]).exports
    #expect(edited.map(\.name) == ["MountingPlate.stl", "MountingPlate.dxf"])
    #expect(edited[0].data != original[0].data)
    #expect(edited[1].data != original[1].data)
    let text = String(decoding: edited[1].data, as: UTF8.self)
    #expect(text.contains("$INSUNITS\n70\n4\n"))
    #expect(text.contains("10\n110.5\n20\n54.0\n30\n0\n40\n3.0\n"))
    #expect(text.split(separator: "\n").filter { $0 == "CIRCLE" }.count == 4)
    #expect(text.split(separator: "\n").filter { $0 == "ARC" }.count == 4)
    #expect(text.split(separator: "\n").filter { $0 == "LINE" }.count == 4)
    #expect(text.hasSuffix("0\nENDSEC\n0\nEOF\n"))
    let solid = try plate(["holeDiameter": "0", "cornerRadius": "0"])
    let box = String(decoding: solid.exports[1].data, as: UTF8.self)
    #expect(!box.contains("CIRCLE") && !box.contains("ARC"))
}
