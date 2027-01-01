import Foundation
import ShakerWorkspace
import Testing

private let model = """
import ShakerEditor
@Editable public struct Planet: Equatable {
    @Editable(value: 9.81, range: 0...20) public var gravity: Float
    @Editable(value: 3) var rings: Int
    @Editable(value: true) var visible: Bool
    @Editable(value: "Earth") var title: String
    var unrelated = 42
}
"""
private let page = """
// 🪐
  #Editor("Home", using: PlanetEditor.self) { Planet() }
#Editor { Planet(gravity: 12) }
"""
private let inputs = ["Models/Planet.swift": model, "Sites.swift": page]

@Test func fieldsAndSitesKeepSourceOrderAcrossFiles() throws {
    let index = EditableSource(sources: inputs)
    #expect(index.sites.map(\.name) == ["Home", "Planet"])
    let home = try #require(index.sites.first)
    #expect(home.path == "Sites.swift")
    #expect(home.modelPath == "Models/Planet.swift")
    #expect(home.line == 2 && home.column == 3)
    #expect(home.editorType == "PlanetEditor")
    #expect(home.modelType == "Planet")
    #expect(home.fields.map(\.name) == ["gravity", "rings", "visible", "title"])
    #expect(home.fields.map(\.kind) == [.number, .integer, .boolean, .string])
    #expect(home.fields.map(\.value) == ["9.81", "3", "true", "Earth"])
    #expect(home.fields.first?.range == 0...20)
    #expect(index.sites.last?.fields.first?.value == "12")
    #expect(index.sites.last?.fields.first?.defaultValue == "9.81")
    let shifted = EditableSource(sources: ["Models/Planet.swift": model, "Sites.swift": "\n" + page])
    #expect(shifted.sites.map(\.id) == index.sites.map(\.id))
}

@Test func setUpdateAndRemoveOverridesAffectOnlyOneSite() throws {
    var files = inputs
    let id = try #require(EditableSource(sources: files).sites.first?.id)
    for (edit, expected) in [
        (EditableSource.Edit.setOverride("7.25"), "Planet(gravity: 7.25)"),
        (.setOverride("10"), "Planet(gravity: 10)"),
        (.removeOverride, "Planet()"),
    ] {
        let index = EditableSource(sources: files)
        let change = try index.rewrite(edit, site: id, field: "gravity", sources: files)
        #expect(change.path == "Sites.swift")
        #expect(change.source == page.replacingOccurrences(of: "Planet()", with: expected))
        files[change.path] = change.source
    }
    #expect(files == inputs)
}

@Test func editingTheDefaultKeepsExplicitValuesAndIsRevisionGuarded() throws {
    let revisions = ["Models/Planet.swift": "abc", "Sites.swift": "def"]
    let index = EditableSource(sources: inputs, revisions: revisions)
    let site = try #require(index.sites.last)
    let update = try index.rewrite(.setDefault("10"), site: site.id, field: "gravity",
                                   sources: inputs, revisions: revisions)
    #expect(update.revision == "abc")
    #expect(update.path == "Models/Planet.swift")
    #expect(update.source == model.replacingOccurrences(of: "9.81", with: "10"))
    var files = inputs
    files[update.path] = update.source
    let next = EditableSource(sources: files)
    #expect(next.sites.map { $0.fields.first?.value } == ["10", "12"])
    #expect(throws: EditableSource.Failure.stale) {
        try index.rewrite(.removeOverride, site: site.id, field: "gravity", sources: files, revisions: revisions)
    }
    #expect(throws: EditableSource.Failure.stale) {
        try index.rewrite(.removeOverride, site: site.id, field: "gravity",
                          sources: inputs, revisions: ["Sites.swift": "expired"])
    }
}

@Test func multilineEditsRespectArgumentOrderAndLineEndings() throws {
    let original = "Planet(\r\n    rings: 4,\r\n    title: \"A\",\r\n)"
    var files = ["Models.swift": model, "Site.swift": "#Editor { \(original) }"]
    let id = try #require(EditableSource(sources: files).sites.first?.id)
    func change(_ edit: EditableSource.Edit, field: String) throws -> String {
        let edit = try EditableSource(sources: files).rewrite(edit, site: id, field: field, sources: files)
        files[edit.path] = edit.source
        return edit.source
    }
    let first = try change(.setOverride("5"), field: "gravity")
    #expect(first.contains("gravity: 5,\r\n    rings: 4"))
    let second = try change(.setOverride("false"), field: "visible")
    #expect(second.contains("rings: 4,\r\n    visible: false,\r\n    title:"))
    _ = try change(.removeOverride, field: "gravity")
    let restored = try change(.removeOverride, field: "visible")
    #expect(restored == "#Editor { \(original) }")
    let last = try change(.removeOverride, field: "title")
    #expect(last == "#Editor { Planet(\r\n    rings: 4,\r\n) }")
}

@Test func annotatedOverridesKeepCommentsOnTheirOriginalFields() throws {
    for comma in ["", ","] {
        let original = """
        #Editor { Planet(
            rings: estimate(1, 2), // Keep this expression 🪐
            // Visibility /* not a block */
            visible: false\(comma) // Shown in winter
        ) }
        """.replacingOccurrences(of: "\n", with: "\r\n")
        var files = ["Models.swift": model, "Site.swift": original]
        let id = try #require(EditableSource(sources: files).sites.first?.id)
        let title = "Cafe\u{301} 👩‍🚀"
        let add = try EditableSource(sources: files).rewrite(.setOverride(title), site: id,
                                                             field: "title", sources: files)
        let expected = original.replacingOccurrences(of: "false\(comma) // Shown in winter",
            with: "false, // Shown in winter\r\n    title: \"\(title)\"\(comma)")
        #expect(add.path == "Site.swift")
        #expect(add.source.utf8.elementsEqual(expected.utf8))
        files[add.path] = add.source
        let changed = EditableSource(sources: files)
        #expect(changed.sites.first?.fields.last?.overrideValue?.utf8.elementsEqual(title.utf8) == true)
        #expect(changed.sites.first?.fields.contains { $0.name == "rings" } == false)
        let reset = try changed.rewrite(.removeOverride, site: id, field: "title", sources: files)
        #expect(reset.source.utf8.elementsEqual(original.utf8))
    }
}

@Test func insertingBeforeANotedArgumentKeepsLeadingAndTrailingCommentsDistinct() throws {
    let original = """
    #Editor { Planet(
        gravity: 10, /* planet
        /* nested */ gravity */
        // Number of rings
        rings: 1
    ) }
    """
    let files = ["Model.swift": model, "Site.swift": original]
    let index = EditableSource(sources: files)
    let id = try #require(index.sites.first?.id)
    let reset = try index.rewrite(.removeOverride, site: id, field: "rings", sources: files)
    let expected = original.replacingOccurrences(of: "gravity: 10,", with: "gravity: 10")
        .replacingOccurrences(of: "\n    rings: 1", with: "")
    #expect(reset.source == expected)

    let gap = original.replacingOccurrences(of: "rings: 1", with: "title: \"Night\"")
        .replacingOccurrences(of: "Number of rings", with: "Label")
    let inputs = ["Model.swift": model, "Site.swift": gap]
    let insert = try EditableSource(sources: inputs).rewrite(.setOverride("4"), site: id,
                                                             field: "rings", sources: inputs)
    #expect(insert.source == gap.replacingOccurrences(of: "// Label", with: "rings: 4,\n    // Label"))
    let edited = ["Model.swift": model, "Site.swift": insert.source]
    let restored = try EditableSource(sources: edited).rewrite(.removeOverride, site: id,
                                                               field: "rings", sources: edited)
    #expect(restored.source == gap)
}

@Test func resettingAnnotatedLiteralsLeavesAValidCallAndEveryComment() throws {
    for (call, cleaned) in [
        ("Planet(/* note */ title: \"a/b\")", "Planet(/* note */)"),
        ("Planet(title /* name */: /* text */ \"a/b\")", "Planet(/* name */ /* text */)"),
        ("Planet(rings: 1, // count\n    title: \"a/b\")", "Planet(rings: 1 // count\n)"),
        ("Planet(title: \"a/b\" /* keep */,)", "Planet(/* keep */)"),
    ] {
        var files = ["Model.swift": model, "Site.swift": "#Editor { \(call) }"]
        let index = EditableSource(sources: files)
        let id = try #require(index.sites.first?.id)
        let reset = try index.rewrite(.removeOverride, site: id, field: "title", sources: files)
        #expect(reset.source == "#Editor { \(cleaned) }")
        files[reset.path] = reset.source
        let next = EditableSource(sources: files)
        #expect(next.sites.first?.fields.last?.value == "Earth")
        let add = try next.rewrite(.setOverride("B"), site: id, field: "title", sources: files)
        files[add.path] = add.source
        #expect(EditableSource(sources: files).sites.first?.fields.last?.value == "B")
    }
}

@Test func inlineAndLineEndingCommentsSurviveAddingAndResettingTheLastOverride() throws {
    for (before, after) in [
        ("rings: 1 /* count */", "rings: 1 /* count */, title: \"B\""),
        ("rings: 1, /* count */", "rings: 1, /* count */ title: \"B\","),
        ("rings: 1 // count  \r\n", "rings: 1, // count  \r\n    title: \"B\"\r\n"),
        ("rings: 1 // count\r", "rings: 1, // count\r    title: \"B\"\r"),
    ] {
        let original = "#Editor { Planet(\(before)) }"
        var files = ["Model.swift": model, "Site.swift": original]
        let index = EditableSource(sources: files)
        let id = try #require(index.sites.first?.id)
        let add = try index.rewrite(.setOverride("B"), site: id, field: "title", sources: files)
        #expect(add.source == "#Editor { Planet(\(after)) }")
        files[add.path] = add.source
        let reset = try EditableSource(sources: files).rewrite(.removeOverride, site: id,
                                                               field: "title", sources: files)
        #expect(reset.source == original)
    }
}

@Test func stringsEscapeInterpolationAndValuesStayWithinTypeAndRange() throws {
    let index = EditableSource(sources: inputs)
    let site = try #require(index.sites.first)
    let value = "Name \"quoted\" \\(neverRun())\nworld"
    let result = try index.rewrite(.setOverride(value), site: site.id, field: "title", sources: inputs)
    #expect(result.source.contains("\\\\(neverRun())"))
    var files = inputs
    files[result.path] = result.source
    let next = EditableSource(sources: files)
    #expect(next.sites.first?.fields.last?.value == value)
    for (field, text) in [("gravity", "20.1"), ("gravity", "nan"), ("gravity", "1e200"), ("gravity", "1); call()"),
                          ("rings", "3.5"), ("visible", "yes")] {
        #expect(throws: EditableSource.Failure.invalidValue) {
            try index.rewrite(.setOverride(text), site: site.id, field: field, sources: inputs)
        }
    }
}

@Test func commentsStringsAndDynamicValuesDoNotBecomeEditableExpressions() throws {
    let file = ##"""
    // #Editor { Planet() }
    /* /* nested */ #Editor { Planet() } */
    let example = #"#Editor("Text") { Planet() }"#
    let pattern = #/#Editor[(]/#
    func test() { #Editor { Planet() } }
    #if DEBUG
    #Editor { Planet() }
    #endif
    #Editor("Live") { Planet(gravity: estimate(1, 2), rings: 4) }
    #Editor("Dynamic") { buildPlanet(for: input) }
    #Editor("Unsafe") { Planet(gravity: 2 * 3) }
    """##
    let files = ["Planet.swift": model, "Sites.swift": file]
    let index = EditableSource(sources: files)
    #expect(index.sites.map(\.name) == ["Live", "Dynamic", "Unsafe"])
    for site in index.sites {
        #expect(!site.fields.contains(where: { $0.name == "gravity" }))
        #expect(throws: EditableSource.Failure.unsupported) {
            try index.rewrite(.setOverride("5"), site: site.id, field: "gravity", sources: files)
        }
    }
    let site = try #require(index.sites.first)
    let result = try index.rewrite(.setOverride("7"), site: site.id, field: "rings", sources: files)
    #expect(result.source == file.replacingOccurrences(of: "rings: 4", with: "rings: 7"))
}

@Test func repeatedModelsAndNonliteralDefaultsAreReadOnly() throws {
    var ambiguous = inputs
    ambiguous["Copies/Planet.swift"] = model
    let index = EditableSource(sources: ambiguous)
    #expect(index.sites.count == 2)
    #expect(index.sites.allSatisfy { $0.fields.isEmpty && $0.modelPath == nil })

    let text = """
    @Editable struct Speed {
        @Editable var speed: Double = 3
        @Editable var interpolated: Double = 1
            + compute()
        @Editable(value: adjust()) var changing: Float
    }
    #Editor { Speed() }
    """
    let files = ["Speed.swift": text]
    let speed = EditableSource(sources: files)
    let site = try #require(speed.sites.first)
    #expect(site.fields.map(\.name) == ["speed"])
    let change = try speed.rewrite(.setDefault("4.5"), site: site.id, field: "speed", sources: files)
    #expect(change.source == text.replacingOccurrences(of: "= 3", with: "= 4.5"))
}

@Test func storedDefaultsAndPartialOverridesUseSwiftNamesEvenWhenLabelsRepeat() throws {
    let original = """
    @Editable struct Orbit {
        @Editable("Planet name 🪐") var title: String = "Earth"
        @Editable("Rings", range: 1...10) var rings: Int = /* count */ 2
        @Editable(range: 0...100) var gravity: Float = 9.81
        @Editable("Rings") var ringsVisible: Bool = true
        @Editable(range: nil) var notes: String = ""
    }
    #Editor { Orbit(rings: 4) }
    #Editor("Orbit", using: OrbitEditor.self) { Orbit(title: "Saturn", gravity: 10) }
    """
    var files = ["Orbits.swift": original]
    let initial = EditableSource(sources: files)
    let first = try #require(initial.sites.first)
    #expect(first.fields.map(\.name) == ["title", "rings", "gravity", "ringsVisible", "notes"])
    #expect(first.fields.map(\.label) == ["Planet name 🪐", "Rings", nil, "Rings", nil])
    #expect(first.fields.map(\.range) == [nil, 1...10, 0...100, nil, nil])
    #expect(throws: EditableSource.Failure.invalidValue) {
        try initial.rewrite(.setDefault("11"), site: first.id, field: "rings", sources: files)
    }
    #expect(throws: EditableSource.Failure.unsupported) {
        try initial.rewrite(.setOverride("3"), site: first.id, field: "Rings", sources: files)
    }
    let updated = try initial.rewrite(.setDefault("5"), site: first.id, field: "rings", sources: files)
    #expect(updated.source == original.replacingOccurrences(of: "/* count */ 2", with: "/* count */ 5"))
    files[updated.path] = updated.source
    let changed = EditableSource(sources: files)
    #expect(changed.sites.map { $0.fields.first { $0.name == "rings" }?.value } == ["4", "5"])
    let reset = try changed.rewrite(.removeOverride, site: first.id, field: "rings", sources: files)
    files[reset.path] = reset.source
    let inherited = EditableSource(sources: files)
    #expect(inherited.sites.map { $0.fields.first { $0.name == "rings" }?.value } == ["5", "5"])
    let edit = try inherited.rewrite(.setOverride("false"), site: first.id, field: "ringsVisible", sources: files)
    #expect(edit.source == reset.source.replacingOccurrences(of: "Orbit()", with: "Orbit(ringsVisible: false)"))
}

@Test func unsupportedStoredDefaultAttributesAndExpressionsRemainReadOnly() throws {
    let original = """
    @Editable struct Sample {
        @Editable("Name") var name: String = "A"
        @Editable(dynamicLabel) var number: Int = 2
        @Editable("Scale", range: bounds()) var scale: Double = 1
        @Editable("Count") var count: Int = estimate(1, 2)
        @Editable("Invalid", value: 0) var invalid: Int = 0
        @Editable(value: true) var visible: Bool
    }
    #Editor { Sample() }
    """
    let files = ["Sample.swift": original]
    let index = EditableSource(sources: files)
    let site = try #require(index.sites.first)
    #expect(site.fields.map(\.name) == ["name", "visible"])
    for name in ["number", "scale", "count", "invalid"] {
        #expect(throws: EditableSource.Failure.unsupported) {
            try index.rewrite(.setDefault("3"), site: site.id, field: name, sources: files)
        }
    }
}
