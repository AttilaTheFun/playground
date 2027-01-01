import Foundation
import ShakerWorkspace
import Testing

private let instancePath = "Sources/Workshop/Harbor.swift"
private let defaultPath = "Sources/LanternKit/Lantern.swift"

@Test @MainActor func undoCrossesInstanceDefaultAndAgentInChronologicalOrder() throws {
    var log = ProjectHistory()
    var scene = SourceDraft("let lantern = Lantern()")
    let source = scene.text
    scene.replace("let lantern = Lantern(height: 0.92)")
    let override = scene.text
    log.record(scene, at: instancePath)
    log.suspend(scene, at: instancePath, opening: defaultPath)
    var model = log.restore(defaultPath, contents: "@Editable(value: 0.68) var height: Double")
    let original = model.text
    model.replace("@Editable(value: 1.06) var height: Double")
    let edited = model.text
    log.record(model, at: defaultPath)
    let agent = EditorConnection(file: URL(fileURLWithPath: defaultPath), read: { model }, write: { draft in
        model = draft
        log.record(draft, at: defaultPath)
    })
    let request = try agent.inspect()
    let response = try agent.replace("@Editable(value: 1.25) var height: Double", revision: request.revision)
    agent.disconnect()
    for expected in [edited, original] {
        let action = try #require(log.next(redo: false))
        #expect(action.path == defaultPath)
        let applied = log.apply(action, at: defaultPath, to: &model)
        #expect(applied)
        #expect(model.text == expected)
        #expect(model.revision != request.revision)
    }
    let sceneUndo = try #require(log.next(redo: false))
    #expect(sceneUndo.path == instancePath)
    log.suspend(model, at: defaultPath, opening: sceneUndo.path)
    scene = log.restore(instancePath, contents: override)
    #expect(log.apply(sceneUndo, at: instancePath, to: &scene))
    #expect(scene.text == source)
    #expect(log.next(redo: false) == nil)
    let redo = try #require(log.next(redo: true))
    #expect(log.apply(redo, at: instancePath, to: &scene))
    #expect(scene.text == override)
    log.suspend(scene, at: instancePath, opening: defaultPath)
    model = log.restore(defaultPath, contents: original)
    for value in [edited, response.source] {
        let action = try #require(log.next(redo: true))
        #expect(action.path == defaultPath)
        #expect(log.apply(action, at: defaultPath, to: &model))
        #expect(model.text == value)
    }
    #expect(log.next(redo: true) == nil)
}

@Test func staleOrSupersededHistoryCannotRewriteTheWrongFile() throws {
    var log = ProjectHistory()
    var first = SourceDraft("old A")
    var second = SourceDraft("old B")
    first.replace("new A")
    log.record(first, at: "a")
    let a = try #require(log.next(redo: false))
    log.suspend(first, at: "a", opening: "b")
    second.replace("caf\u{e9}")
    log.record(second, at: "b")
    let b = try #require(log.next(redo: false))
    #expect(!log.apply(a, at: "a", to: &first))
    #expect(!log.apply(b, at: "a", to: &first))
    #expect(first.text == "new A")
    log.suspend(second, at: "b", opening: "a")
    // Equivalent Swift strings can still reflect a change in the checkout.
    second = log.restore("b", contents: "cafe\u{301}")
    #expect(!log.apply(b, at: "b", to: &second))
    #expect(second.text.utf8.elementsEqual("cafe\u{301}".utf8))
    #expect(log.next(redo: false) == a)
    // Even the same text and path must not authorize a different history.
    var fresh = SourceDraft("other")
    fresh.replace(first.text)
    #expect(!log.apply(a, at: "a", to: &fresh))
    #expect(fresh.text == "new A")
    #expect(log.next(redo: false) == nil)
}

@Test func typingGroupsStopAtAutosaveAndSwitchAndNewEditsDiscardGlobalRedo() throws {
    var log = ProjectHistory()
    var file = SourceDraft("a")
    for value in ["ab", "abc", "abcd"] {
        file.type(value)
        log.record(file, at: "a")
    }
    file.endTyping()
    file.type("abcde")
    log.record(file, at: "a")
    log.suspend(file, at: "a")
    file = log.restore("a", contents: "abcde")
    file.type("abcdef")
    log.record(file, at: "a")
    for value in ["abcde", "abcd", "a"] {
        let action = try #require(log.next(redo: false))
        #expect(log.apply(action, at: "a", to: &file))
        #expect(file.text == value)
    }
    #expect(log.next(redo: false) == nil)
    let pending = try #require(log.next(redo: true))
    log.suspend(file, at: "a", opening: "b")
    var b = log.restore("b", contents: "b")
    b.replace("new b")
    log.record(b, at: "b")
    #expect(log.next(redo: true) == nil)
    file = log.restore("a", contents: "a")
    #expect(!log.apply(pending, at: "a", to: &file))
    #expect(file.text == "a")
}

@Test func boundedProjectHistoryKeepsTheFileBeingReopenedAndReleasesOldActions() throws {
    var log = ProjectHistory()
    for index in 0...12 {
        var file = SourceDraft("before")
        file.replace("after")
        log.record(file, at: "\(index)")
        log.suspend(file, at: "\(index)", opening: "0")
    }
    for index in (0...12).reversed() where index != 1 {
        let action = try #require(log.next(redo: false))
        #expect(action.path == "\(index)")
        var saved = log.restore(action.path, contents: "after")
        #expect(log.apply(action, at: action.path, to: &saved))
        #expect(saved.text == "before")
    }
    #expect(log.next(redo: false) == nil)
    let removed = log.restore("1", contents: "after")
    #expect(!removed.canUndo)
}
