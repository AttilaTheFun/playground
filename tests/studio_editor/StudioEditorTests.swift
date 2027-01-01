import Foundation
import ShakerGeometry
import ShakerRendering
import ShakerScene
import ShakerWorkspace
import Testing

@Test func focusPickTransformAndRenderAnAuthoredObject() async throws {
    let source = """
    let gallery = Scene("Exhibit") {
        Node("plinth", geometry: .box(size: [2, 0.1, 2]), material: .oak)
        Vase(height: 0.54, neck: 0.07, segments: 24).positioned([0.2, 0.05, 0])
    }
    """
    let sites = StudioDocument.sites(in: source)
    let selected = try #require(sites.last)
    let doc = try #require(StudioDocument(source: source, siteID: selected.id))
    var cache = MeshCache()
    let scene = try StudioEditorScene(doc.objects, cache: &cache)
    let camera = scene.focus(selected.id, from: Camera(), aspect: 1.5)
    let size = Point2(96, 64)
    #expect(try scene.pick(size / 2, camera: camera, viewport: size) == selected.id)
    let handle = try #require(scene.handle(for: selected.id, tool: .move, axis: 0, camera: camera, viewport: size))
    let x = handle.applying([10, 0]).position.x
    let next = try doc.setting("x", to: Double(x))
    let edited = try next.replacing(in: source)
    let updated = try StudioEditorScene(StudioDocument.sites(in: edited), cache: &cache)
    #expect(updated.frame.objects.last?.basis.origin.x == x)
    #expect(cache.count == 2)
    let before = try await scene.render(camera: camera, viewport: size)
    let after = try await updated.render(camera: camera, viewport: size)
    #expect(before.starts(with: [137, 80, 78, 71]))
    #expect(after != before)
}

@Test func fieldModelProjectsToTheSameSceneAsSwiftConstructors() throws {
    let index = EditableSource(sources: [
        "Model.swift": """
        @Editable struct Ball {
            @Editable(value: "sphere") var shape: String
            @Editable(value: 0.25) var radius: Float
            @Editable(value: 1.2) var y: Float
            @Editable(value: 0.37) var rotationZ: Float
            @Editable(value: 2) var scale: Float
        }
        """,
        "Page.swift": "#Editor { Ball() }",
    ])
    let id = try #require(index.sites.first?.id)
    let doc = try #require(StudioDocument(index: index, siteID: id))
    let call = """
    Node("ball", geometry: .sphere(radius: 0.25))
        .positioned([0, 1.2, 0]).rotated(0.37, around: [0, 0, 1]).scaled(2)
    """
    var cache = MeshCache()
    let direct = try StudioEditorScene(StudioDocument.sites(in: call), cache: &cache)
    let fields = try StudioEditorScene(doc.objects, cache: &cache)
    #expect(direct.nodes.first?.geometry == fields.nodes.first?.geometry)
    #expect(direct.nodes.first?.transform == fields.nodes.first?.transform)
}

@Test func assemblyFramingAndMaterialContextSurviveSelection() throws {
    let source = """
    let gold = Material("Gold", [0.98, 0.65, 0.32], metallic: 0.93, roughness: 0.24, pattern: .brushed)
    let display = Scene("Gallery") {
        Node("left", geometry: .box(size: [1, 1, 0.1]), material: gold).positioned([-1, 0, 0])
        Node("right", geometry: .box(size: [1, 1, 0.1]), material: gold).positioned([1, 0, 0])
    }
    """
    let sites = StudioDocument.sites(in: source)
    let left = try #require(sites.first)
    let right = try #require(sites.last)
    var cache = MeshCache()
    let scene = try StudioEditorScene(sites, cache: &cache)
    #expect(scene.nodes[0].material.base.metallic == 0.93)
    #expect(scene.nodes[0].material.base.roughness == 0.24)
    #expect(scene.nodes[0].material.pattern == .brushed)
    #expect(left["metallic"] == nil)
    #expect(cache.count == 1)
    for aspect: Float in [0.45, 1.8] {
        let camera = scene.home(left.id, aspect: aspect)
        #expect(camera.forward.z < -0.98)
        let viewport = Point2(300 * aspect, 300)
        for (i, object) in scene.frame.objects.enumerated() {
            let center = try #require(camera.project(object.basis.origin, aspect: aspect))
            let hit = try scene.pick(center * viewport, camera: camera, viewport: viewport)
            #expect(hit == sites[i].id)
            for vertex in object.mesh.vertices {
                let point = try #require(camera.project(object.basis.point(vertex.position), aspect: aspect))
                #expect(point.x > 0 && point.x < 1 && point.y > 0 && point.y < 1)
            }
        }
        let focus = scene.focus(right.id, from: camera, aspect: aspect)
        #expect(focus.target.x == 1)
        #expect(scene.frameAll(from: focus, aspect: aspect).target == .zero)
    }
    let document = try #require(StudioDocument(source: source, siteID: left.id))
    let moved = try document.setting("x", to: 1.5, on: right.id).replacing(in: source)
    #expect(StudioDocument.sites(in: moved).map(\.id) == [left.id, right.id])
}

@Test func companionReferenceAndReadOnlySelection() throws {
    let author = "Sources/Editors/Authoring.swift"
    let model = "Sources/Gallery/Display.swift"
    let files = [
        author: """
        import Gallery
        import ShakerEditor
        #Editor("Display") { Display.assembly }
        """,
        model: """
        public enum Display {
            static let accent = 7
            public static var assembly: Node {
                Node("assembly") {
                    Node("ball", geometry: .sphere(radius: 0.3))
                    ornaments
                }
            }
        }
        """,
        "Sources/Gallery/Details.swift": "let stamp = 1",
    ]
    let assembly = Node("assembly") {
        Node("ball", geometry: .sphere(radius: 0.3))
        Node("ornaments") {
            for i in 1...2 {
                Node("tile-\(i)", geometry: .box(size: [0.2, 0.2, 0.2]), material: .oak)
                    .positioned([Float(i), 0, 0])
            }
        }.positioned([0, 0.3, 0])
    }
    let path = "Resources/Gallery/Studio/Display.assembly.json"
    let bytes = try StudioCompanion.capture(assembly, including: ["ornaments"], resource: path, modelPath: model, sources: files)
    #expect(try StudioCompanion.capture(assembly, including: ["ornaments"], resource: path, modelPath: model, sources: files) == bytes)
    // Exercise the same directory grant and inventory that the native
    // editor uses. Optional resources require a complete, indexed path.
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    for (path, source) in files.merging(["Package.swift": "import PackageDescription"], uniquingKeysWith: { $1 }) {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(source.utf8).write(to: file)
    }
    let first = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
    let content = try ProjectContent.read(first)
    let item = try #require(content.documents.first?.primary)
    let capture = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: capture.deletingLastPathComponent(), withIntermediateDirectories: true)
    try bytes.write(to: capture)
    #expect(try content.studioWithContext(item, in: first)?.companion == nil)
    let indexed = try first.refreshed(includingResources: true)
    #expect(try content.studioWithContext(item, in: indexed)?.companion?.instances.count == 2)
    try Data(repeating: 0, count: StudioDocument.companionByteLimit + 1).write(to: capture)
    #expect(throws: ProjectExportError.self) { try content.studioWithContext(item, in: indexed) }
    try FileManager.default.removeItem(at: capture)
    let other = root.appendingPathComponent("Unrelated.json")
    try bytes.write(to: other)
    try FileManager.default.createSymbolicLink(at: capture, withDestinationURL: other)
    #expect(throws: ProjectExportError.self) { try content.studioWithContext(item, in: indexed) }
    #expect(content.studio(item)?.objects.count == 1)
    let archive = String(decoding: bytes, as: UTF8.self)
    #expect(!archive.contains("public enum Display"))
    #expect(!archive.contains("#Editor"))
    #expect(!archive.contains("let stamp"))
    func load(_ sources: [String: String], _ key: String, _ data: Data) throws -> StudioDocument {
        let source = try #require(sources[key])
        let site = try #require(StudioDocument.sites(in: source).first)
        let document = try #require(StudioDocument(source: source, siteID: site.id))
        let reference = try #require(StudioDocument.editorLocations(in: sources)[key]?[site.id])
        return try document.loadingCompanion(data, for: reference, in: sources)
    }
    let document = try load(files, model, bytes)
    let context = try #require(document.companion)
    var cache = MeshCache()
    let preview = try StudioEditorScene(document.objects, cache: &cache, context: context)
    let original = try Frame(Scene("Reference") { assembly.children })
    #expect(preview.frame.objects.count == 3)
    #expect(cache.count == 2)
    #expect(preview.frame.objects.map(\.basis) == original.objects.map(\.basis))
    #expect(preview.frame.objects.map(\.key) == original.objects.map(\.key))
    #expect(preview.frame.objects.map(\.material) == original.objects.map(\.material))
    let camera = preview.frameAll(from: Camera(eye: [0, 0, 1], target: .zero), aspect: 1)
    let uv = try #require(camera.project(original.objects[1].basis.origin, aspect: 1))
    #expect(try preview.pick(uv, camera: camera, viewport: [1, 1]) == nil)
    guard case .context(let hit) = try preview.hit(uv, camera: camera, viewport: [1, 1]) else {
        Issue.record("A saved object must never yield an editable ID")
        return
    }
    #expect(hit == "ornaments/tile-1")
    var changed = files
    changed[model] = try document.setting("radius", to: 0.42).replacing(in: files[model]!)
    #expect(try load(changed, model, bytes).companion == context)
    let updated = try load(changed, model, bytes)
    let next = try StudioEditorScene(updated.objects, cache: &cache, context: updated.companion)
    #expect(next.frame.objects.first?.key.geometry == .sphere(radius: 0.42))
    #expect(next.frame.objects.dropFirst().map(\.basis) == original.objects.dropFirst().map(\.basis))
    var changedHelper = changed
    changedHelper[model] = changed[model]?.replacingOccurrences(of: "accent = 7", with: "accent = 8")
    #expect(throws: StudioDocument.CompanionFailure.stale) { try load(changedHelper, model, bytes) }
    var scientific = files
    scientific[model] = files[model]?.replacingOccurrences(of: "radius: 0.3", with: "radius: 4.2e-1")
    #expect(try load(scientific, model, bytes).companion == context)
    let location = try #require(StudioDocument.editorLocations(in: files)[model]?[document.siteID])
    #expect(location.companionPath == path)
    var ambiguous = files
    ambiguous["Sources/Editors/Duplicate.swift"] = files[author]
    #expect(throws: StudioDocument.CompanionFailure.stale) {
        try document.loadingCompanion(bytes, for: location, in: ambiguous)
    }
    changed["Sources/Gallery/Details.swift"] = "let stamp = 2"
    #expect(throws: StudioDocument.CompanionFailure.stale) { try load(changed, model, bytes) }
    var renamed = files
    let newPath = "Sources/Gallery/Renamed.swift"
    renamed[newPath] = renamed.removeValue(forKey: model)
    #expect(throws: StudioDocument.CompanionFailure.stale) { try load(renamed, newPath, bytes) }
    renamed = files
    renamed[author] = files[author]?.replacingOccurrences(of: "assembly", with: "display")
    renamed[model] = files[model]?.replacingOccurrences(of: "assembly", with: "display")
    #expect(throws: StudioDocument.CompanionFailure.stale) { try load(renamed, model, bytes) }
    renamed = files
    renamed["Sources/Editors/Updated.swift"] = renamed.removeValue(forKey: author)
    #expect(throws: StudioDocument.CompanionFailure.stale) { try load(renamed, model, bytes) }
    for bad in [Data("{}".utf8), Data(count: StudioDocument.companionByteLimit + 1)] {
        #expect(throws: StudioDocument.CompanionFailure.invalid) { try load(files, model, bad) }
    }
}
