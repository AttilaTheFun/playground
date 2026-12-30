import Foundation
import Physics
import ShakerAnimation
import ShakerDocument
import ShakerGeometry
import ShakerScene
import Testing

private func study() -> Document {
    Document(
        Scene("Study") {
            Node("display") { Vase().oak().varnished().physical(mass: 0.7) }
        }, sources: ["Shape.swift": "// Profile"])
}

@Test func serializeAndEdit() throws {
    let base = study()
    let file = try base.encoded()
    let decoded = try Document.read(file)
    #expect(decoded == base)
    #expect(try decoded.encoded() == file)
    var editor = try Editor(decoded)
    let path = "display/vase"
    try editor.select(path)
    let commands: [Edit] = [
        .set(path: path, field: "geometry.bulge", value: 0.1),
        .set(path: path, field: "system.Physics.RigidBody.mass", value: 1.2),
        .set(path: path, field: "material.layer.0", value: 0.4),
        .set(path: path, field: "position.z", value: 3.4),
    ]
    let batch = try JSONDecoder().decode([Edit].self, from: JSONEncoder().encode(commands))
    try editor.apply(batch)
    let node = try #require(editor.selected)
    #expect(node.transform.position.z == 3.4)
    #expect(node.component(RigidBody.type)?["mass"] == 1.2)
    #expect(node.material.layers.first?.amount == 0.4)
    #expect(node.properties.first { $0.id == "geometry.bulge" }?.value == 0.1)
    #expect(editor.revision == 1)
    editor.undo()
    #expect(editor.document == base)
    editor.redo()
    #expect(editor.selected == node)
    #expect(editor.revision == 3)
}

@Test func gestureHistory() throws {
    var editor = try Editor(study())
    let path = "display/vase"
    try editor.select(path)
    for i in 0..<100 {
        try editor.apply([.set(path: path, field: "position.x", value: Float(i))], group: "drag")
    }
    editor.endGesture()
    try editor.apply([.remove(path: "display")])
    #expect(editor.selected == nil)
    editor.undo()
    #expect(editor.selection == path)
    #expect(editor.selected?.transform.position.x == 99)
    editor.undo()
    #expect(!editor.canUndo)
    #expect(editor.selected?.transform.position.x == 0)
    try editor.apply([.set(path: path, field: "geometry.neck", value: 0.032)])
    #expect(!editor.canRedo)
}

@Test func atomicFailure() throws {
    var editor = try Editor(study())
    for edit in [
        Edit.add(parent: nil, node: Node("display")),
        .add(parent: "display", node: Node("bad", geometry: .sphere(radius: -1))),
        .set(path: "display/vase", field: "geometry.segments", value: 13.5),
        .source(file: "../parent.swift", swift: ""),
        .set(path: "display/vase", field: "scale.x", value: 0),
    ] {
        #expect(throws: (any Error).self) {
            try editor.apply([.rename(path: "display", name: "Lost"), edit])
        }
    }
    #expect(editor.revision == 0)
    #expect(!editor.canUndo)
    #expect(editor.document == study())
    var data = try study().encoded()
    data = Data(
        String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"version\" : 1", with: "\"version\" : 9")
            .utf8)
    #expect(throws: SceneError.invalidDocument) { try Document.read(data) }
}

@Test func clipSeekAndLoop() throws {
    var base = study()
    let track = Track("display", .rotation(axis: [0, 0, 1]), [.init(0, 0), .init(2, 4 * .pi)])
    let swelling = Track(
        "display/vase", .property("geometry.bulge"), [.init(0, 0), .init(2, 1)], interpolation: .smooth)
    base.animation = Clip("Spin", duration: 2, tracks: [track, swelling])
    let doc = try Document.read(base.encoded())
    #expect(doc.animation?.keyCount == 4)
    var clip = try #require(doc.animation)
    clip.tracks.append(Track("display", .property("position.x"), [.init(0, 1), .init(1, 2)]))
    try clip.keyCamera(at: 1, camera: doc.scene.camera, in: doc.scene)
    #expect(clip.keyCount == 7)
    let quarter = try doc.pose(at: 0.5)
    let group = try #require(quarter.node(at: "display"))
    #expect((group.transform.direction([1, 0, 0]) - Vector3(-1, 0, 0)).length < 1e-5)
    #expect(try swelling.sample(at: 0.5) == 0.15625)
    #expect(try doc.pose(at: 2.5, looping: true) == quarter)
    #expect(try doc.pose(at: -1.5, looping: true) == quarter)
    #expect(try doc.pose(at: 0.5) == quarter)
    #expect(try doc.pose(at: 3) == doc.pose(at: 2))
    var editor = try Editor(doc)
    #expect(throws: SceneError.self) { try editor.apply([.remove(path: "display/vase")]) }
    try editor.apply([.animate(nil), .remove(path: "display/vase")])
    #expect(editor.document.animation == nil)
    editor.undo()
    #expect(editor.document == doc)
}

@Test func discreteTrackValidation() throws {
    var discrete = Track("display/vase", .property("geometry.segments"), [.init(0, 8), .init(1, 64)])
    let scene = study().scene
    #expect(throws: SceneError.self) { try Clip("Step", duration: 1, tracks: [discrete]).validate(for: scene) }
    discrete.interpolation = .hold
    try Clip("Step", duration: 1, tracks: [discrete]).validate(for: scene)
    #expect(try discrete.sample(at: 0.999) == 8)
    #expect(try discrete.sample(at: 1) == 64)
    #expect(throws: SceneError.self) {
        try Clip("Duplicate", duration: 1, tracks: [discrete, discrete]).validate(for: scene)
    }
    discrete.keys.append(.init(1, 24))
    #expect(throws: SceneError.self) {
        try Clip("Out of order", duration: 1, tracks: [discrete]).validate(for: scene)
    }
}

@Test func versionsAreIndependent() throws {
    let fm = FileManager.default
    let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: directory) }
    let store = Archive(directory: directory)
    #expect(try store.versions().isEmpty)
    var doc = study()
    let a = try store.save(doc)
    doc.scene.name = "../My / new room"
    doc.drafts = ["Radius.swift": "func broken("]
    let b = try store.save(doc)
    try Data([1, 2]).write(to: directory.appendingPathComponent(".unfinished.pending"))
    var invalid = doc
    invalid.drafts = ["../escape": "bad"]
    #expect(throws: SceneError.invalidDocument) { try store.save(invalid) }
    #expect(a != b)
    #expect(try store.versions().count == 2)
    #expect(try store.open(a) == study())
    #expect(try store.open(b) == doc)
    #expect(throws: SceneError.invalidDocument) { try store.open("../" + a) }
}

@Test func orbitAroundTargetAndFocus() throws {
    let start = Camera(eye: [0, 0, 3], target: .zero, apertureRadius: 0.01)
    let end = Camera(eye: [0, 0, -1], target: .zero, apertureRadius: 0.03, focusDistance: 0.5)
    let track = CameraTrack([CameraKey(0, start), CameraKey(2, end)])
    var doc = study()
    doc.animation = Clip("Orbit", duration: 2, tracks: [], camera: track)
    let restored = try Document.read(doc.encoded())
    let mid = try restored.pose(at: 1).camera
    #expect(abs(mid.eye.length - 2) < 0.00001)
    #expect(abs(mid.eye.z) < 0.00001)
    #expect(abs((mid.apertureRadius ?? 0) - 0.02) < 0.00001)
    #expect(abs((mid.focusDistance ?? 0) - 1.75) < 0.00001)
    #expect(try restored.pose(at: 2).camera == end)
    #expect(try restored.pose(at: 2, looping: true).camera == start)
    for c in [start, mid, end, Camera(eye: [-2, 5, -7], up: [1, 1, 1])] {
        #expect((c.orientation.rotate([0, 0, -1]) - c.forward).length < 0.00001)
        #expect((c.orientation.rotate([0, 1, 0]) - c.vertical).length < 0.00001)
    }
    var invalid = track
    invalid.keys[1].time = 0
    #expect(throws: SceneError.self) { try invalid.validate(duration: 2) }
}

@Test func environmentHistoryRetainsEmbeddedImage() throws {
    let map = try EnvironmentMap.softboxes()
    var editor = try Editor(study())
    try editor.apply([.environment(map)])
    var adjusted = map
    for intensity: Float in [0.5, 0.7, 1.25] {
        adjusted.intensity = intensity
        try editor.apply([.environment(adjusted)], group: "environment.intensity")
    }
    let loaded = try Document.read(editor.document.encoded())
    #expect(loaded.scene.environment == adjusted)
    editor.undo()
    #expect(editor.document.scene.environment == map)
    editor.undo()
    #expect(editor.document.scene.environment == nil)
    editor.redo()
    #expect(editor.document.scene.environment == map)
    var invalid = adjusted
    invalid.intensity = -1
    #expect(throws: SceneError.self) { try editor.apply([.environment(invalid)]) }
    #expect(editor.document.scene.environment == map)
}

@Test func recordingPreservesOtherKeysAndCoalescesDrags() throws {
    let base = study()
    var editor = try Editor(base)
    try editor.apply([.animate(Clip("Move", duration: 4, tracks: []))])
    func motion(_ t: Float, _ x: Float?) -> Edit {
        .key(path: "display", target: .property("position.x"), time: t, value: x)
    }
    try editor.apply([motion(4, 2)])
    let first = editor.document
    for x: Float in [0.1, 0.5, 0.75] { try editor.apply([motion(2, x)], group: "first move") }
    editor.endGesture()
    let recorded = editor.document
    let clip = try #require(recorded.animation)
    #expect(clip.times(for: "display") == [0, 2, 4])
    #expect(try recorded.pose(at: 1).node(at: "display")?.transform.position.x == 0.375)
    #expect(recorded.scene == base.scene)
    editor.undo()
    #expect(editor.document == first)
    editor.redo()
    #expect(editor.document == recorded)
    #expect(throws: SceneError.self) { try editor.apply([motion(3, 0.1), motion(5, 1)]) }
    #expect(editor.document == recorded)
    try editor.apply([motion(2, nil)])
    #expect(editor.document == first)
    try editor.apply([motion(0, nil), motion(4, nil)])
    #expect(editor.document.animation?.tracks.isEmpty == true)
}

@Test func recordingCameraAndUnwrappedRotation() throws {
    var doc = study()
    doc.animation = Clip("Turn", duration: 3, tracks: [])
    var camera = doc.scene.camera
    camera.eye.x += 1
    let turn = Track.Target.rotation(axis: [0, 1, 0])
    let batch: [Edit] = [
        .key(path: "display", target: turn, time: 3, value: 4 * .pi),
        .keyCamera(time: 3, camera: camera),
    ]
    var editor = try Editor(doc)
    try editor.apply(JSONDecoder().decode([Edit].self, from: JSONEncoder().encode(batch)))
    let saved = try Document.read(editor.document.encoded())
    #expect(saved.animation?.times(for: nil) == [0, 3])
    #expect(saved.animation?.camera?.keys.first?.camera == doc.scene.camera)
    #expect(try saved.pose(at: 3).camera == camera)
    #expect(try saved.animation?.tracks.first?.sample(at: 1.5) == 2 * .pi)
    #expect(throws: SceneError.self) {
        try editor.apply([.key(path: "display", target: .rotation(axis: [1, 0, 0]), time: 1, value: 0.5)])
    }
    #expect(editor.document == saved)
    try editor.apply([.keyCamera(time: 0, camera: nil), .keyCamera(time: 3, camera: nil)])
    #expect(editor.document.animation?.camera == nil)
}

@Test func rebuildingReplacesTheSceneAndSourceTogether() throws {
    var initial = study()
    initial.sources["Scene.swift"] = "first"
    initial.drafts = ["Scene.swift": "typo"]
    var editor = try Editor(initial)
    try editor.select("display/vase")
    let revised = Scene("Rebuilt") { Node("display") { Vase().steel() } }
    try editor.apply([.rebuild(scene: revised, swift: "second")])
    #expect(editor.selection == "display/vase")
    #expect(editor.document.drafts?["Scene.swift"] == nil)
    #expect(editor.document.sources["Scene.swift"] == "second")
    let accepted = editor.document
    let invalid = Scene("Bad mesh") { Node("prop", geometry: .sphere(radius: -1)) }
    #expect(throws: (any Error).self) {
        try editor.apply([.rebuild(scene: invalid, swift: "bad")])
    }
    #expect(editor.document == accepted)
    editor.undo()
    #expect(editor.document == initial)
    editor.redo()
    #expect(editor.document == accepted)
}

@Test func animatedFinishFollowsTheLayerAcrossMovesAndDeletion() throws {
    let path = "display/vase"
    var editor = try Editor(study())
    try editor.apply([
        .finish(path: path, change: .append(.init(.dust, amount: 0.2))),
        .finish(path: path, change: .append(.init(.dust, amount: 0.8))),
        .animate(Clip("Weather", duration: 2, tracks: [])),
        .key(path: path, target: .property("material.layer.2"), time: 0, value: 0.12),
    ])
    let initial = editor.document
    let edits: [Edit] = [
        .finish(path: path, change: .base(.steel)),
        .finish(path: path, change: .move(from: 2, to: 1)),
        .finish(path: path, change: .remove(0)),
        .set(path: path, field: "material.emission.red", value: 5),
        .set(path: path, field: "material.frequency", value: 3),
    ]
    let roundTrip = try JSONDecoder().decode([Edit].self, from: JSONEncoder().encode(edits))
    try editor.apply(roundTrip)
    let accepted = editor.document
    let paint = try #require(accepted.scene.node(at: path)?.material)
    #expect(paint.name == "Brushed steel")
    #expect(paint.layers.map(\.amount) == [0.8, 0.2])
    #expect(paint.base.emission.x == 5 && paint.frequency == 3)
    #expect(accepted.animation?.tracks.first?.target == .property("material.layer.0"))
    let posed = try accepted.pose(at: 0)
    #expect(posed.node(at: path)?.material.layers.map(\.amount) == [0.12, 0.2])
    for change: FinishEdit in [.remove(0), .move(from: 0, to: -1), .append(.init(.wet, amount: 2))] {
        #expect(throws: SceneError.self) { try editor.apply([.finish(path: path, change: change)]) }
        #expect(editor.document == accepted)
    }
    editor.undo()
    #expect(editor.document == initial)
    editor.redo()
    #expect(editor.document == accepted)
}

@Test func finalSliderValueAfterLiftBelongsToTheSameUndoStep() throws {
    let original = study()
    let map = try EnvironmentMap.softboxes()
    let path = "display/vase"
    for field in ["position.x", "environment.intensity", "geometry.height"] {
        var editor = try Editor(original)
        var gesture = SliderGesture()
        func edit(_ value: Float) -> Edit {
            if field == "environment.intensity" {
                var next = map
                next.intensity = value
                return .environment(next)
            }
            return .set(path: path, field: field, value: value)
        }
        func drag(_ value: Float) throws {
            gesture.editingChanged(true)
            try editor.apply([edit(value - 0.001)], group: gesture.group(field))
            gesture.editingChanged(false)
            try editor.apply([edit(value)], group: gesture.group(field))
        }
        try drag(0.643)
        let first = editor.document
        try drag(0.511)
        let second = editor.document
        #expect(second != first)
        editor.undo()
        #expect(editor.document == first)
        editor.undo()
        #expect(editor.document == original)
        #expect(!editor.canUndo)
        editor.redo()
        #expect(editor.document == first)
    }
}

@Test func pickerSessionsAndAccessibilityAdjustmentsHaveIndependentUndoSteps() throws {
    let path = "display/vase"
    for recording in [false, true] {
        var original = study()
        if recording { original.animation = Clip("Color", duration: 3, tracks: []) }
        var editor = try Editor(original)
        var colors = ColorEdits()
        var time = ContinuousClock.now
        func pick(_ values: [Float]) throws {
            time += .seconds(1)
            for value in values {
                time += .milliseconds(70)
                let edits = ["red", "green", "blue"].map { channel -> Edit in
                    let field = "material." + channel
                    if recording {
                        return .key(path: path, target: .property(field), time: 1, value: value)
                    }
                    return .set(path: path, field: field, value: value)
                }
                try editor.apply(edits, group: colors.group(path + "/material", at: time))
            }
        }
        try pick([0.2, 0.3, 0.4])
        let first = editor.document
        try pick([0.6, 0.7, 0.8])
        #expect(editor.document != first)
        editor.undo()
        #expect(editor.document == first)
        editor.undo()
        #expect(editor.document == original)
    }

    var editor = try Editor(study())
    var gesture = SliderGesture()
    let field = "geometry.height"
    for value: Float in [0.3, 0.4, 0.5] {
        gesture.editingChanged(true)
        try editor.apply([.set(path: path, field: field, value: value)], group: gesture.group(field))
        gesture.editingChanged(false)
    }
    for expected: Float in [0.4, 0.3] {
        editor.undo()
        #expect(editor.document.scene.node(at: path)?.properties.first { $0.id == field }?.value == expected)
    }
}

@Test func interactiveExportOmitsEditingState() throws {
    var file = study()
    file.sources["Scene.swift"] = "SECRET_COMPILED"
    file.drafts = ["Scene.swift": "SECRET_DRAFT"]
    let data = try Presentation(file, framing: .portrait, tap: .focus, sound: true).encoded()
    #expect(!String(decoding: data, as: UTF8.self).contains("SECRET"))
    let value = try JSONDecoder().decode(Presentation.self, from: data)
    #expect(value.document.scene == file.scene)
    #expect(value.document.sources.isEmpty && value.document.drafts == nil && value.document.generatedScene == nil)
    #expect(value.framing.aspect == 9.0 / 16 && value.tap == .focus && value.sound)
    for bad in [Data(), Data(repeating: 0, count: 22), Data(repeating: 255, count: 256)] {
        #expect(throws: SceneError.self) { try value.website(player: bad) }
    }
}

@Test func savingAndUndoCompareContentIndependentlyOfPreviewRevision() throws {
    var editor = try Editor(study())
    try editor.select("display/vase")
    #expect(!editor.hasUnsavedChanges)
    let rename = Edit.rename(path: "display/vase", name: "Tall vase")
    try editor.apply([rename], group: "drag")
    #expect(editor.hasUnsavedChanges)
    editor.markSaved()
    let savedRevision = editor.revision
    try editor.apply([.hide(path: "display/vase", hidden: true)], group: "drag")
    #expect(editor.hasUnsavedChanges)
    editor.undo()
    #expect(editor.revision > savedRevision)
    #expect(!editor.hasUnsavedChanges)
    editor.redo()
    #expect(editor.hasUnsavedChanges)
    editor.undo()
    editor.undo()
    #expect(editor.hasUnsavedChanges)
    try editor.apply([rename])
    #expect(!editor.hasUnsavedChanges)
}

@Test func exportsUsePortableSceneNames() {
    var doc = study()
    doc.scene.name = "../Café:  夜 / lamp\n"
    #expect(doc.exportName == "Café 夜 lamp")
    doc.scene.name = ".../ .."
    #expect(doc.exportName == "Scene")
    doc.scene.name = String(repeating: "🎬", count: 100)
    #expect(doc.exportName.utf8.count == 160)
}

@Test func swiftFileBrowserPreservesRelativePathsAndDrafts() throws {
    var doc = study()
    doc.sources["Models/Shape.swift"] = "struct Shape {}"
    doc.sources["Notes.txt"] = "Not code"
    doc.drafts = ["Shape.swift": "struct Draft {", "Sketch/天空.swift": "// draft"]
    let loaded = try Document.read(doc.encoded())
    #expect(loaded.swiftPaths == ["Models/Shape.swift", "Shape.swift", "Sketch/天空.swift"])
    #expect(loaded.sources["Shape.swift"] == "// Profile")
    #expect(loaded.drafts?["Shape.swift"] == "struct Draft {")
    #expect(loaded == doc)
    doc.sources = [:]
    doc.drafts = nil
    #expect(doc.swiftPaths.isEmpty)
}

@Test func referenceDraftsKeepTheirOwnSavePointsAndNeverChangeTheScene() throws {
    var doc = study()
    let nested = "Props/Shape.swift"
    doc.sources[nested] = "// café"
    doc.drafts = ["Shape.swift": "// previous draft", "Notes.swift": "// draft only"]
    var files = SourceDrafts()
    #expect(files.text(for: "Shape.swift", in: doc) == "// previous draft")
    files.edit("// cafe\u{301}", at: nested, in: doc)
    files.edit("", at: "Notes.swift", in: doc)
    files.edit("// Profile", at: "Shape.swift", in: doc)
    files.edit("ignored", at: "Missing.swift", in: doc)
    #expect(files.unsaved == [nested, "Shape.swift", "Notes.swift"])
    var copy = doc
    files.apply(to: &copy)
    let reopened = try Document.read(copy.encoded())
    #expect(reopened.sources == doc.sources)
    #expect(reopened.scene == doc.scene)
    #expect(reopened.drafts?["Shape.swift"] == nil)
    #expect(reopened.drafts?["Notes.swift"] == "")
    #expect(reopened.drafts?[nested]?.utf8.elementsEqual("// cafe\u{301}".utf8) == true)
    #expect(SourceDrafts().text(for: nested, in: reopened)?.utf8.elementsEqual("// cafe\u{301}".utf8) == true)
    #expect(try Presentation(doc).encoded() == Presentation(reopened).encoded())
    files.markSaved()
    files.edit("// previous draft", at: "Shape.swift", in: doc)
    #expect(files.unsaved == ["Shape.swift"])
    files.edit("// Profile", at: "Shape.swift", in: doc)
    #expect(files.unsaved.isEmpty)
    files.edit("// café", at: nested, in: doc)
    #expect(files.unsaved == [nested])
}

@Test func draftOnlyFilesKeepTheirNamesEvenIfTheyMatchAnImplicitTemplate() throws {
    var doc = study()
    doc.storeDraft("// default", for: "Radius.swift", defaultSource: "// default")
    #expect(doc.drafts == nil)
    doc.drafts = ["Radius.swift": "// draft only"]
    doc.storeDraft("// default", for: "Radius.swift", defaultSource: "// default")
    #expect(doc.drafts?["Radius.swift"] == "// default")
}
