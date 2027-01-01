import Foundation
import ShakerEditorDescription
import ShakerWorkspace
import Testing

private let editors = """
import ShakerEditorDescription
let editors = EditorConfiguration(editors: [
    .source,
    .editor("Orbit", product: "OrbitKit", type: "OrbitEditor", accepts: .type("Planet")),
    .editor("Body", product: "GravityKit", type: "GravityEditor", accepts: .conforming(to: "Body")),
    .editor("Other", product: "OtherKit", type: "Widget", accepts: .type("Bird")),
])
"""
private let draft = """
@Editable struct Planet: Body {
    @Editable(value: 9.81) var gravity: Double
}
#Editor { Planet() }
#Editor("Explicit", using: GravityEditor.self) { Planet() }
"""
private let modulePath = "Resources/GravityKit/GravityEditor.wasm"
private let wasm = Data([0, 97, 115, 109, 1, 0, 0, 0])

private func withEditorFolder(_ body: (URL, URL) throws -> Void) throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let module = root.appendingPathComponent(modulePath)
    try files.createDirectory(at: module.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    try Data("fatalError()".utf8).write(to: root.appendingPathComponent("Package.swift"))
    try Data(editors.utf8).write(to: root.appendingPathComponent("Editor.swift"))
    try wasm.write(to: module)
    try body(root, module)
}

@Test func discoveryUsesLiteralRegistrationsAndOnlyIndexedArtifactNames() throws {
    try withEditorFolder { root, module in
        let plain = try #require(try SwiftPackageFolder(opening: root))
        let noResources = try GuestEditorCatalog(package: plain)
        #expect(noResources.entries.allSatisfy { $0.artifactPath == nil })
        let package = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        let catalog = try GuestEditorCatalog(package: package)
        let index = EditableSource(sources: ["Planet.swift": draft])
        let first = try #require(index.sites.first)
        let last = try #require(index.sites.last)
        #expect(catalog.matching(first).map(\.id) == ["OrbitKit.OrbitEditor", "GravityKit.GravityEditor"])
        #expect(catalog.matching(last).map(\.id) == ["GravityKit.GravityEditor"])
        let entry = try #require(catalog.matching(last).first)
        #expect(entry.artifactPath == modulePath)
        let reviewed = try entry.load(in: package)
        let picked = try GuestEditorArtifact(selected: module)
        #expect(picked.name == "GravityEditor.wasm" && picked.data == reviewed.data)
        try Data("other".utf8).write(to: module)
        #expect(reviewed.data == wasm)
        #expect(throws: GuestEditorArtifact.Failure.self) { try entry.load(in: package) }
        #expect(throws: GuestEditorArtifact.Failure.self) { try GuestEditorArtifact(selected: module) }
    }
}

@Test func catalogRejectsMalformedDeclarationsAndSwappedResourcePaths() throws {
    try withEditorFolder { root, module in
        let package = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        let entry = try #require(try GuestEditorCatalog(package: package).entries.first { $0.artifactPath != nil })
        let files = FileManager.default
        try Data("call()".utf8).write(to: root.appendingPathComponent("Editor.swift"))
        #expect(throws: EditorConfiguration.Failure.self) { try GuestEditorCatalog(package: package) }
        let alias = root.appendingPathComponent("Other.wasm")
        try files.moveItem(at: module, to: alias)
        try files.createSymbolicLink(at: module, withDestinationURL: alias)
        #expect(throws: ProjectExportError.self) { try entry.load(in: package) }
        #expect(throws: ProjectExportError.self) { try GuestEditorArtifact(selected: module) }
        try files.removeItem(at: module)
        try files.linkItem(at: alias, to: module)
        #expect(throws: ProjectExportError.self) { try entry.load(in: package) }
    }
}

@MainActor @Test func protocolRegistrationCanReviewBeforeConsumingAnEdit() throws {
    let index = EditableSource(sources: ["Planet.swift": draft])
    let site = try #require(index.sites.last)
    let catalog = GuestEditorCatalog(configuration: try EditorConfiguration(manifest: editors), inventory: nil)
    let entry = try #require(catalog.matching(site).first)
    let session = try WasmEditorSession(index: index, siteID: site.id, registration: entry.registration, fields: ["gravity"])
    struct Grant: Decodable { let generation: String }
    let nonce = try JSONDecoder().decode(Grant.self, from: session.snapshot()).generation
    let reply = try JSONEncoder().encode(["generation": nonce, "field": "gravity", "value": "7.5"])
    let review = try session.proposal(reply)
    #expect(review.field == "gravity" && review.previous == "9.81" && review.value == "7.5")
    #expect(try session.rewrite(reply, sources: ["Planet.swift": draft]).source.contains("Planet(gravity: 7.5)"))
}
