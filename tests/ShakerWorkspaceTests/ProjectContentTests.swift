import Foundation
import ShakerEditorDescription
import ShakerMedia
import ShakerWorkspace
import Testing

private let projectEditor = """
import ShakerEditor
@Editable struct Star: Movable, Sendable {
    @Editable(value: "sphere") var shape: String
    @Editable(value: 3.5, range: 1...10) var radius: Double
}
"""

@Test func projectContentReadsCrossFileSitesAndChangesOnlyTheRequestedDeclaration() throws {
    let files = [
        "Editor.swift": """
            import ShakerEditorDescription
            let editors = EditorConfiguration(editors: [
                .studio,
                .editor("Move", product: "Tools", type: "DragEditor", accepts: .conforming(to: "Movable")),
                .editor("Paint", product: "Tools", type: "PaintEditor", accepts: .type("Star"))
            ], navigator: .content)
            """,
        "Star.swift": projectEditor, "Document.swift": "#Editor(\"Sun\") { Star() }",
        "Unrelated.swift": "struct Utility {}",
    ]
    let content = ProjectContent(sources: files)
    #expect(content.problem == nil)
    #expect(!content.configuration.allowsSource)
    #expect(content.configuration.navigator == .content)
    let entries = content.items(in: "Document.swift")
    #expect(Set(entries.map(\.editor)) == ["3D Studio", "Move", "Paint", "Inspector"])
    let studio = try #require(entries.first { $0.editor == "3D Studio" })
    let model = try #require(content.studio(studio))
    let id = model.siteID
    let instance = try content.rewrite(.setOverride("5"), siteID: id, field: "radius")
    #expect(instance.path == "Document.swift")
    #expect(instance.source == "#Editor(\"Sun\") { Star(radius: 5) }")
    let change = try content.rewrite(.setDefault("4"), siteID: id, field: "radius")
    #expect(change.path == "Star.swift")
    #expect(change.source == projectEditor.replacingOccurrences(of: "3.5", with: "4"))
}

@Test func registeredMediaUsesItsSemanticNameAndRespectsDisabledEditors() throws {
    let song = try MediaDocument.audio(AudioRecipe()).swiftSource()
    let image = try MediaDocument.image(ImageRecipe()).swiftSource()
    let content = ProjectContent(sources: [
        "Editor.swift": "import ShakerEditorDescription\nlet editors = EditorConfiguration(editors: [.audio], navigator: .content)",
        "Sources/Art/RecordSleeve.swift": image,
        "Sources/Art/SecondTake.swift": song,
    ])
    #expect(content.items.map(\.name) == ["Second Take"])
    let entry = try #require(content.items.first)
    #expect(content.media(entry) == .audio(AudioRecipe()))
    #expect(content.items(in: "Sources/Art/RecordSleeve.swift").isEmpty)
}

@Test func sourceTypingAndVisualGesturesShareTheirHistory() {
    var draft = SourceDraft("A")
    draft.type("AB")
    draft.type("ABC")
    let revision = draft.revision
    draft.replace("ABC with an effect")
    draft.undo()
    #expect(draft.text == "ABC")
    #expect(draft.revision != revision)
    draft.undo()
    #expect(draft.text == "A")
    draft.redo()
    draft.redo()
    #expect(draft.text == "ABC with an effect")
}

@Test @MainActor func switchingFromAnAgentEditedDefaultRechecksStudioBeforeWriting() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".shaker")
    let model = "Sources/ProjectLibrary/Torus.swift"
    let instance = "Sources/ProjectLibrary/Ring.swift"
    let original = """
    @Editable struct Torus {
        @Editable("Ring radius (m)", range: 0.3...1.4) var radius: Double = 0.6
        @Editable("Tube radius (m)", range: 0.03...0.25) var tube: Double = 0.14
    }
    """
    let site = "#Editor(\"Sun Ring\") { Torus(radius: 0.72) }"
    var files = try ProjectTemplate.library.files(named: "Rings")
    files[model] = Data(original.utf8)
    files[instance] = Data(site.utf8)
    _ = try ProjectBundle.create(at: root, files: files)
    defer { try? FileManager.default.removeItem(at: root) }
    let package = try #require(try SwiftPackageFolder(opening: root))
    var draft = SourceDraft(original)
    var history = ProjectHistory()
    let agent = EditorConnection(file: root.appendingPathComponent(model), read: { draft }, write: {
        draft = $0
        history.record($0, at: model)
    })
    let old = try ProjectContent.read(package, replacing: model, with: draft)
    let studio = try #require(old.items.first { $0.editor == "3D Studio" })
    let inspector = try #require(old.items.first { $0.editor == "Inspector" })
    #expect(old.includes(draft, at: model))
    let revision = try agent.inspect().revision
    _ = try agent.replace(original.replacingOccurrences(of: "0.14", with: "0.22"), revision: revision)
    #expect(!old.includes(draft, at: model))
    #expect(throws: EditableSource.Failure.stale) {
        try old.checkVisualEdit(studio, writing: instance, in: package, active: model, draft: draft)
    }
    var saved = try package.open(model)
    saved.draft = Data(draft.text.utf8)
    try saved.save()
    agent.disconnect()
    history.suspend(draft, at: model, opening: instance)
    let ring = history.restore(instance, contents: site)
    // The file switch overtook the old scan. Replacing only Ring.swift would
    // preserve the obsolete default, so the host must read the saved sources.
    let fresh = try ProjectContent.read(package, replacing: instance, with: ring)
    #expect(fresh.studio(studio)?.objects.first?["tube"] == 0.22)
    try fresh.checkVisualEdit(inspector, writing: model, in: package, active: instance, draft: ring)
    try fresh.checkVisualEdit(studio, writing: instance, in: package, active: instance, draft: ring)
    #expect(throws: EditableSource.Failure.stale) {
        try fresh.checkVisualEdit(studio, writing: model, in: package, active: instance, draft: ring)
    }
    #expect(throws: EditableSource.Failure.stale) {
        try old.checkVisualEdit(studio, writing: instance, in: package, active: instance, draft: ring)
    }
    #expect(history.next(redo: false)?.path == model)
    draft = history.restore(model, contents: draft.text)
    let action = try #require(history.next(redo: false))
    #expect(history.apply(action, at: model, to: &draft))
    #expect(draft.text == original)
    #expect(!old.includes(draft, at: model))
    #expect(try package.open(instance).original == Data(site.utf8))
}

@Test func studioRejectsAnInactiveModelChangedOnDisk() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".shaker")
    let model = "Sources/ProjectLibrary/Star.swift"
    let instance = "Sources/ProjectLibrary/Sun.swift"
    let draft = SourceDraft("#Editor { Star() }")
    var files = try ProjectTemplate.library.files(named: "Stars")
    files[model] = Data(projectEditor.utf8)
    files[instance] = Data(draft.text.utf8)
    _ = try ProjectBundle.create(at: root, files: files)
    defer { try? FileManager.default.removeItem(at: root) }
    let package = try #require(try SwiftPackageFolder(opening: root))
    let before = try ProjectContent.read(package, replacing: instance, with: draft)
    let item = try #require(before.items.first { $0.editor == "3D Studio" })
    let edited = projectEditor.replacingOccurrences(of: "3.5", with: "6.5")
    try Data(edited.utf8).write(to: root.appendingPathComponent(model), options: .atomic)
    #expect(throws: EditableSource.Failure.stale) {
        try before.checkVisualEdit(item, writing: instance, in: package, active: instance, draft: draft)
    }
    let fresh = try ProjectContent.read(package, replacing: instance, with: draft)
    #expect(fresh.studio(item)?.objects.first?["radius"] == 6.5)
    try fresh.checkVisualEdit(item, writing: instance, in: package, active: instance, draft: draft)
    #expect(try package.open(model).original == Data(edited.utf8))
    #expect(try package.open(instance).original == Data(draft.text.utf8))
}

@Test func readingProjectContentDoesNotEvaluateTheRegistrationFile() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".shaker")
    _ = try ProjectTemplate.library.create(at: root)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data("fatalError()".utf8).write(to: root.appendingPathComponent("Editor.swift"))
    let folder = try #require(try SwiftPackageFolder(opening: root))
    let content = try ProjectContent.read(folder)
    #expect(content.problem != nil)
    #expect(content.configuration.editors == [.source])
    let value = SourceDraft(ProjectTemplate.editor)
    let revised = try ProjectContent.read(folder, replacing: "Editor.swift", with: value)
    #expect(revised.revisions["Editor.swift"] == value.revision)
    #expect(revised.configuration.editors.contains(.studio))
}

@MainActor @Test func matchingRegistrationsRemainDistinctAndGuestAppliesOnlyAtItsSite() throws {
    var files = [
        "Editor.swift": """
        import ShakerEditorDescription
        let editors = EditorConfiguration(editors: [
            .editor("Adjust", product: "First", type: "Size", accepts: .type("Star")),
            .editor("Adjust", product: "Second", type: "Motion", accepts: .conforming(to: "Movable"))
        ])
        """,
        "Model.swift": projectEditor,
        "Study.swift": "#Editor(\"Sun\") { Star() }",
        "Backdrop.swift": try MediaDocument.image(ImageRecipe()).swiftSource(),
    ]
    let content = ProjectContent(sources: files)
    let items = content.items(in: "Study.swift").filter { $0.editor == "Adjust" }
    #expect(Set(items.compactMap(\.registrationID)) == ["First.Size", "Second.Motion"])
    let chosen = try #require(items.first { $0.registrationID == "Second.Motion" })
    let guest = try #require(content.guest(for: chosen, inventory: nil))
    #expect(guest.id == "Second.Motion")
    let site = try #require(content.index.sites.first)
    let session = try WasmEditorSession(index: content.index, siteID: site.id,
                                        registration: guest.registration, fields: ["radius"])
    struct Grant: Decodable { var generation: String }
    let generation = try JSONDecoder().decode(Grant.self, from: session.snapshot()).generation
    let reply = try JSONEncoder().encode(["generation": generation, "field": "radius", "value": "4.5"])
    files["Study.swift"] = "#Editor(\"Sun\") { Star(radius: 3) }"
    let newer = ProjectContent(sources: files)
    #expect(throws: EditableSource.Failure.stale) { try newer.rewrite(reply, from: session) }
    let applied = try content.rewrite(reply, from: session)
    #expect(applied.path == "Study.swift")
    #expect(applied.source == "#Editor(\"Sun\") { Star(radius: 4.5) }")
}

@Test func frozenImageDataDoesNotConsumeTheModelScanBudget() throws {
    let image = ImageInput.rgb(width: 1024, height: 640, base64: String(repeating: "A", count: 1024 * 640 * 4))
    let recipe = ImageRecipe(source: image, frozen: image)
    let source = try MediaDocument.image(recipe).swiftSource()
    #expect(source.utf8.count > 4_194_304)
    let content = ProjectContent(sources: [
        "A.swift": source, "Model.swift": projectEditor, "Scene.swift": "#Editor(\"Sun\") { Star() }",
    ])
    #expect(content.items(in: "A.swift").first?.isFrozen == true)
    #expect(content.items(in: "Scene.swift").contains { $0.editor == "Inspector" })
}

@Test func oneDocumentPerSiteWithAuthorOrderedEditorsAndDistinctEqualTitles() throws {
    let config = """
    import ShakerEditorDescription
    let editors = EditorConfiguration(editors: [
        .editor("Move", product: "Tools", type: "DragEditor", accepts: .conforming(to: "Movable")),
        .studio
    ], navigator: .content)
    """
    var files = [
        "Editor.swift": config, "Star.swift": projectEditor,
        "Duo.swift": "#Editor(\"Twin\") { Star() }\n#Editor(\"Twin\") { Star(radius: 7) }",
    ]
    let content = ProjectContent(sources: files)
    let documents = content.documents
    #expect(documents.count == 2)
    #expect(Set(documents.map(\.id)).count == 2)
    for document in documents {
        #expect(document.primary.name == "Twin")
        #expect(document.primary.editor == "Move")
        #expect(document.representations.map(\.editor) == ["Move", "3D Studio", "Inspector"])
        for alternate in document.representations {
            #expect(content.representations(of: alternate) == document.representations)
        }
    }
    files["Duo.swift"] = "#Editor(\"Twin\") { Star(radius: 2) }\n#Editor(\"Twin\") { Star(radius: 7) }"
    #expect(ProjectContent(sources: files).documents.map(\.id) == documents.map(\.id))
}

@Test func insertingTextBeforeAStaticFactoryPreservesItsStudioIdentity() throws {
    let source = """
    enum Display {
        static var assembly: Node {
            Node("assembly") { Node("ball", geometry: .sphere(radius: 0.6)) }
        }
    }
    """
    let path = "Sources/Decor/Ball.swift"
    let model = ProjectContent(sources: [path: source])
    let shifted = ProjectContent(sources: [path: "// Header\n\n" + source])
    let item = try #require(model.documents.first?.primary)
    let later = try #require(shifted.documents.first?.primary)
    #expect(item.id == later.id)
    #expect(item.line + 2 == later.line)
}

@Test func incrementalContentMatchesReopeningAcrossDocumentsAndManifestChanges() throws {
    let a = "Sources/Gallery/Art.swift"
    let b = "Sources/Tools/Launch.swift"
    let media = "Sources/Gallery/Album.swift"
    let photo = try MediaDocument.image(ImageRecipe()).swiftSource()
    let audio = try MediaDocument.audio(AudioRecipe()).swiftSource()
    let scene = """
    struct Exhibit {
        static func first() -> Scene {
            Scene("A") { Vase(height: 0.34) }
        }
    }
    """
    let launch = "import Gallery\n#Editor(\"Sculpture\") { Exhibit.first() }"
    var files = [a: scene, b: launch, media: photo, "Model.swift": projectEditor,
                 "Stage.swift": "#Editor(\"Sirius\") { Star() }"]
    var current = ProjectContent(sources: files)
    let sculpture = try #require(current.documents.first { $0.primary.name == "Sculpture" })
    let photoEntry = try #require(current.documents.first { $0.primary.path == media })
    let title = current.projectionRevision(for: sculpture)
    let thumbnail = current.projectionRevision(for: photoEntry)
    let same = current.replacingSource(at: a, with: scene, revision: "selected")
    #expect(same.projectionRevision(for: sculpture) == title)
    #expect(same.projectionRevision(for: photoEntry) == thumbnail)
    #expect(same.revisions[a] == "selected")
    let edits = [
        (a, scene.replacingOccurrences(of: "0.34", with: "0.41")),
        (b, launch + "\n#Editor(\"Ambiguous\") { Exhibit.first() }"),
        ("Sources/Gallery/Copy.swift", scene),
        (b, launch),
        ("Sources/Gallery/Copy.swift", "// gone"),
        ("Model.swift", projectEditor.replacingOccurrences(of: "3.5", with: "2.6")),
        (media, audio),
        ("Editor.swift", "not a valid manifest"),
        ("Editor.swift", "import ShakerEditorDescription\nlet editors = EditorConfiguration(editors: [.audio, .studio])"),
        (media, photo), (a, "// removed"), (a, scene), (media, scene),
    ]
    for (i, edit) in edits.enumerated() {
        let (path, text) = edit
        files[path] = text
        current = current.replacingSource(at: path, with: text, revision: String(i))
        let fresh = ProjectContent(sources: files, revisions: [path: String(i)])
        #expect(current.items == fresh.items)
        #expect(current.index == fresh.index)
        #expect(current.problem == fresh.problem)
        for entry in current.items {
            #expect(current.studio(entry) == fresh.studio(entry))
            #expect(current.media(entry) == fresh.media(entry))
        }
        if i == 0 {
            #expect(current.projectionRevision(for: sculpture) != title)
            #expect(current.projectionRevision(for: photoEntry) == thumbnail)
        }
        if path == media { #expect(current.projectionRevision(for: photoEntry) != thumbnail) }
    }
}

@Test func openingAChangedResourceRenewsTheThumbnailEvenWhenSourceIsIdentical() throws {
    let photo = try MediaDocument.image(ImageRecipe(source: .resource("Resources/Kit/Art.bmp"))).swiftSource()
    let inputs = ["Sources/Kit/Cover.swift": photo]
    let initial = ProjectContent(sources: inputs)
    let updated = ProjectContent(sources: inputs)
    let cover = try #require(initial.documents.first)
    #expect(initial.projectionRevision(for: cover) != updated.projectionRevision(for: cover))
}

@Test func studioGalleryHonorsNamedEntriesAndKeepsHelpersAvailableInFiles() throws {
    let title = "Sources/Author/Views.swift"
    let helper = "Sources/Workshop/Display.swift"
    let sources = [
        title: "import Workshop\n#Editor(\"Night Light\") { Work.lamp() }",
        "Sources/Workshop/Lamp.swift": """
        struct Work {
            static func lamp() -> Scene {
                Scene("Display") { Vase(height: 0.36) }
            }
        }
        """,
        helper: "let surface = Scene(\"Counter\") { Vase(height: 0.29) }",
        "Sources/Other/Mini.swift": "let separate = Scene(\"Other\") { Vase(height: 0.12) }",
    ]
    let project = ProjectContent(sources: sources)
    #expect(project.gallery.map(\.primary.name).sorted() == ["Mini", "Night Light"])
    let cabinet = try #require(project.items(in: helper).first)
    #expect(project.studio(cabinet) != nil)
    let automatic = project.replacingSource(at: title, with: "// no explicit editors", revision: "next")
    #expect(automatic.gallery.map(\.primary.name).sorted() == ["Display", "Lamp", "Mini"])
}
