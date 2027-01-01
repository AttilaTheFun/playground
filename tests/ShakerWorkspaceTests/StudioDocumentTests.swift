import Foundation
import ShakerWorkspace
import Testing

private let stillLife = """
let glaze = Material("Sea", [0.1, 0.4, 0.7], roughness: 0.23)
let scene = Scene("Gallery") {
    Node("table", geometry: .box(size: [3, 0.25, 2], bevel: 0.02), material: .oak)
        .positioned([0, -0.125, 0])
    Vase(height: 0.43, /* pot */ base: 0.081, neck: 0.046, segments: 64)
        .positioned([0.25, 0, /* front */ -0.12]).material(glaze)
        .physical(mass: 0.67, friction: 0.12)
}
"""

@Test func studioReplacesOnlyTheSelectedLiteral() throws {
    let sites = StudioDocument.sites(in: stillLife)
    #expect(sites.map(\.name) == ["table", "Vase"])
    let item = try #require(sites.last)
    #expect(item.line == 5 && item.column == 5)
    #expect(item.color == [0.1, 0.4, 0.7])
    let document = try #require(StudioDocument(source: stillLife, siteID: item.id))
    let moved = try document.setting("z", to: 0.33)
    let edited = try moved.replacing(in: stillLife)
    #expect(edited == stillLife.replacingOccurrences(of: "-0.12]", with: "0.33]"))
    #expect(StudioDocument.sites(in: "// 🏺\n" + edited).map(\.id) == sites.map(\.id))
    #expect(throws: EditableSource.Failure.stale) { try moved.replacing(in: stillLife + " ") }
    #expect(throws: EditableSource.Failure.unsupported) { try moved.setting("x", to: 0) }
    let table = try #require(sites.first)
    let wider = try document.setting("width", to: 4.5, on: table.id)
    #expect(try wider.replacing(in: stillLife).contains("size: [4.5, 0.25, 2]"))
    #expect(wider.change?.siteID == table.id)
    #expect(throws: EditableSource.Failure.invalidValue) { try document.setting("height", to: .nan) }
    #expect(throws: EditableSource.Failure.invalidValue) { try document.setting("neck", to: 0.001) }
    #expect(throws: EditableSource.Failure.invalidValue) { try document.setting("segments", to: 12.5) }
    #expect(throws: EditableSource.Failure.invalidValue) { try document.setting("bevel", to: 0.14, on: table.id) }
}

@Test func studioChainsTransformsAndKeepsTheSameObjectAfterReindexing() throws {
    let item = try #require(StudioDocument.sites(in: stillLife).last)
    var text = stillLife
    for (name, value) in [("rotationX", 0.42), ("rotationY", -0.26), ("scale", 1.2), ("scale", 1.3)] {
        let document = try #require(StudioDocument(source: text, siteID: item.id))
        text = try document.setting(name, to: value).replacing(in: text)
    }
    #expect(text.contains(".scaled(1.3).rotated(-0.26, around: [0, 1, 0]).rotated(0.42, around: [1, 0, 0])"))
    #expect(text.contains(".positioned([0.25, 0, /* front */ -0.12]).material(glaze)"))
    #expect(text.contains(".physical(mass: 0.67, friction: 0.12)"))
}

@Test func studioSkipsDynamicModelsAndScopesScenesIndependently() throws {
    let source = """
    // Vase(height: 1)
    let text = "Vase(height: 1)"
    #if DEBUG
    Vase(height: 1)
    #endif
    Vase(height: compute())
    Vase(height: 1).positioned([0, floorLevel, 0])
    Vase(height: 1).rotated(.pi)
    Vase(height: 1).scaled(1).scaled(2)
    Vase(height: 1).rotated(1, around: [1, 0, 1])
    let a = Scene("A") {
        for _ in 0..<4 { Vase(height: 1) }
        if showExtra { Vase(height: 1) } else { Vase(height: 2) }
        Node("group") { Vase(height: 1) }.scaled(0.5)
        Node("ball", geometry: .sphere(radius: 1)).scaled([2, 1, 3])
        Node("post", geometry: .cylinder(radius: 1, height: 2))
    }
    let b = Scene("B") {
        Node("loop", geometry: .torus(radius: 1, tube: 0.25))
    }
    """
    let sites = StudioDocument.sites(in: source)
    #expect(sites.map(\.shape) == ["sphere", "cylinder", "torus"])
    let first = try #require(sites.first)
    let doc = try #require(StudioDocument(source: source, siteID: first.id))
    #expect(doc.objects.count == 2)
    #expect(try doc.setting("scaleX", to: 4).replacing(in: source).contains(".scaled([4.0, 1, 3])"))
    #expect(try doc.setting("x", to: 2).replacing(in: source).contains(".positioned([2.0, 0, 0])"))
    #expect(StudioDocument.sites(in: source + "{").isEmpty)
    let custom = "let model = Vase(height: 1).customBuilder().positioned([1, 2, 3])"
    let item = try #require(StudioDocument.sites(in: custom).first)
    #expect(item["height"] == 1 && item["x"] == 1 && item["scale"] == nil)
}

@Test func studioProjectsEditableFieldsAcrossProductFiles() throws {
    let files = [
        "Shape.swift": """
        @Editable struct Planet {
            @Editable(value: "sphere") var shape: String
            @Editable(value: 1.0, range: 0.1...3.0) var radius: Float
            @Editable(value: 0) var x: Double
        }
        """,
        "Preview.swift": "#Editor(\"World\") { Planet(x: 0.2) }",
    ]
    let index = EditableSource(sources: files)
    let site = try #require(index.sites.first)
    let doc = try #require(StudioDocument(index: index, siteID: site.id))
    #expect(doc.objects.first?.shape == "sphere")
    #expect(doc.objects.first?["x"] == 0.2)
    let change = try #require(doc.setting("radius", to: 2.5).change)
    let replacement = try index.rewrite(change.edit, site: change.siteID, field: change.field, sources: files)
    #expect(replacement.path == "Preview.swift")
    #expect(replacement.source.contains("Planet(radius: 2.5, x: 0.2)"))
    #expect(throws: EditableSource.Failure.invalidValue) { try doc.setting("radius", to: 3.1) }
    #expect(throws: EditableSource.Failure.unsupported) { try doc.setting("y", to: 1) }
}

@Test func gesturesExpireWhenInheritanceOrRevisionChangesWithoutMovingTheModel() throws {
    let model = """
    @Editable struct Sphere {
        @Editable("Radius", range: 0.1...1) var radius: Double = 0.6
    }
    """
    var draft = SourceDraft("#Editor { Sphere() }")
    let firstRevision = draft.revision
    func projection(_ text: String, _ revisions: [String: String] = [:]) throws -> StudioDocument {
        let index = EditableSource(sources: ["Model.swift": model, "Scene.swift": text], revisions: revisions)
        let site = try #require(index.sites.first)
        return try #require(StudioDocument(index: index, siteID: site.id))
    }
    let inherited = try projection(draft.text)
    let started = try projection(draft.text, ["Scene.swift": draft.revision])
    draft.replace("#Editor { Sphere(radius: 0.6) }")
    let explicit = try projection(draft.text)
    #expect(inherited.objects == explicit.objects)
    #expect(inherited != explicit)
    draft.undo()
    let restored = try projection(draft.text, ["Scene.swift": draft.revision])
    #expect(restored.objects == started.objects)
    #expect(restored != started)
    #expect(try projection(draft.text, ["Model.swift": "a"]) != projection(draft.text, ["Model.swift": "b"]))
    #expect(try projection(draft.text, ["Scene.swift": firstRevision, "Unrelated.swift": "c"]) == started)
}

@Test func studioNeverSubstitutesAPreviewDefaultForAnAuthoredDimension() throws {
    let model = """
    @Editable struct Torus {
        @Editable("Ring radius (m)", range: 0.3...1.4) var radius: Double = 0.6
        @Editable("Tube radius (m)", range: 0.03...0.25) var tube: Double = 0.14
        @Editable("Caption") var title: String = "Sun"
    }
    """
    let source = "#Editor { Torus(radius: 1.6) }"
    let content = ProjectContent(sources: ["Model.swift": model, "Ring.swift": source])
    let declaration = try #require(content.index.sites.first)
    #expect(declaration.fields.first?.value == "1.6")
    #expect(content.items.map(\.editor) == ["Inspector"])
    let reset = try content.rewrite(.removeOverride, siteID: declaration.id, field: "radius")
    let repaired = content.replacingSource(at: reset.path, with: reset.source, revision: "reset")
    let ring = try #require(repaired.items.compactMap { repaired.studio($0) }.first?.objects.first)
    #expect(ring["radius"] == 0.6 && ring["tube"] == 0.14)

    let invalidDefault = model.replacingOccurrences(of: "= 0.6", with: "= 1.6")
    let invalid = repaired.replacingSource(at: "Model.swift", with: invalidDefault, revision: "invalid")
    #expect(invalid.items.map(\.editor) == ["Inspector"])
    let fixed = try invalid.rewrite(.setDefault("0.8"), siteID: declaration.id, field: "radius")
    let edited = invalid.replacingSource(at: fixed.path, with: fixed.source, revision: "valid")
    #expect(edited.items.compactMap { edited.studio($0) }.first?.objects.first?["radius"] == 0.8)
    let dynamic = edited.replacingSource(at: "Ring.swift", with: "#Editor { Torus(radius: custom()) }",
                                         revision: "unknown")
    #expect(dynamic.items.map(\.editor) == ["Inspector"])
    let caption = edited.replacingSource(at: "Ring.swift", with: "#Editor { Torus(title: custom()) }",
                                         revision: "caption")
    #expect(caption.items.compactMap { caption.studio($0) }.first?.objects.first?["radius"] == 0.8)
}

@Test func studioEditsOnlyLiteralMaterialAndDynamicsParameters() throws {
    let source = """
    let scene = Scene("Impact") {
        Node("shelf", geometry: .box(size: [3, 0.1, 1])).collider()
        Vase(height: 0.45)
            .material(Material("Teal", [0.1, 0.5, 0.6], metallic: 0.2, roughness: 0.16))
            .physical(mass: 0.65, bounce: 0.14, friction: drag)
            .destructible(energy: /* J */ 0.61, pieces: 9)
    }
    """
    let sites = StudioDocument.sites(in: source)
    let shelf = try #require(sites.first)
    #expect(shelf["rotationX"] == nil && shelf["x"] == 0)
    let vase = try #require(sites.last)
    #expect(vase["blue"] == 0.6 && vase["metallic"] == 0.2 && vase["roughness"] == 0.16)
    #expect(vase["friction"] == nil && vase["mass"] == 0.65 && vase["bounce"] == 0.14)
    let document = try #require(StudioDocument(source: source, siteID: vase.id))
    for (name, value, from, to) in [
        ("energy", 1.22, "/* J */ 0.61", "/* J */ 1.22"),
        ("pieces", 21, "pieces: 9", "pieces: 21"),
        ("green", 0.23, "[0.1, 0.5, 0.6]", "[0.1, 0.23, 0.6]"),
    ] {
        let result = try document.setting(name, to: value).replacing(in: source)
        #expect(result == source.replacingOccurrences(of: from, with: to))
    }
    for (key, value) in [("pieces", 9.5), ("pieces", 33), ("mass", 0), ("green", -0.1), ("bounce", 1.1)] {
        #expect(throws: EditableSource.Failure.invalidValue) { try document.setting(key, to: value) }
    }
    #expect(StudioDocument.sites(in: stillLife).last?["green"] == nil)
}

@Test func studioTitlesResolveReferencesAcrossRenamesAndSeparateFactories() throws {
    let factories = """
    public enum Exhibit {
        public static func first() -> Scene {
            Scene("A") { Vase(height: 0.34) }
        }
    }
    extension Exhibit {
        public static var second: Node {
            Node("group") {
                Node("post", geometry: .cylinder(radius: 0.1, height: 2))
                Node("light", geometry: .sphere(radius: 0.35))
            }
        }
    }
    """
    let path = "Sources/Gallery/UnrelatedName.swift"
    let authoring = "Sources/Authoring/Scenes.swift"
    var sources = [path: factories, authoring: """
    import Gallery
    import ShakerEditor
    #Editor("Artwork") { Exhibit.first() }
    #Editor("Lights") { Exhibit.second }
    """]
    let content = ProjectContent(sources: sources)
    let links = content.items(in: authoring)
    #expect(links.map(\.name) == ["Artwork", "Lights"])
    #expect(links.map { $0.line(in: authoring) } == [3, 4])
    #expect(links.allSatisfy { $0.path == path && content.studio($0) != nil })
    #expect(content.items(in: path) == links)
    let sites = StudioDocument.sites(in: factories)
    let titles = try #require(StudioDocument.editorTitles(in: sources)[path])
    #expect(sites.map { titles[$0.id] } == ["Artwork", "Lights", "Lights"])
    let locations = try #require(StudioDocument.editorLocations(in: sources)[path])
    #expect(locations.values.allSatisfy { $0.path == authoring })
    #expect(sites.map { locations[$0.id]?.line } == [3, 4, 4])
    var windows = sources
    windows[authoring] = sources[authoring]?.replacingOccurrences(of: "\n", with: "\r\n")
    #expect(StudioDocument.editorLocations(in: windows)[path] == locations)
    let selection = try #require(sites.last)
    #expect(StudioDocument(source: factories, siteID: selection.id)?.objects.count == 2)
    sources["Sources/Second/Clash.swift"] = factories
    #expect(StudioDocument.editorTitles(in: sources)[path] == titles)
    sources[authoring] = "import Second\n" + sources[authoring]!
    #expect(StudioDocument.editorTitles(in: sources).isEmpty)
    sources.removeValue(forKey: "Sources/Second/Clash.swift")
    sources[authoring]! += "\n#Editor(\"Duplicate\") { Exhibit.first() }"
    #expect(StudioDocument.editorTitles(in: sources)[path]?.count == 2)
    sources[authoring] = """
    import Gallery
    #if FEATURE
    #Editor("A") { Exhibit.first() }
    #endif
    #Editor("B") { Exhibit.first(arg) }
    #Editor("C") { Exhibit.second() }
    #Editor("D") { Exhibit.second.scaled(1) }
    """
    #expect(StudioDocument.editorTitles(in: sources).isEmpty)
}
