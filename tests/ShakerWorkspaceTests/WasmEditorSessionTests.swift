import Foundation
import ShakerEditorDescription
import ShakerWorkspace
import Testing

private let fixture = [
    "Models/Planet.swift": """
    @Editable struct Planet {
        @Editable(value: 9.81, range: 0...20) var gravity: Double
        @Editable(value: "private") var note: String
    }
    """,
    "Sites.swift": """
    #Editor("One", using: GravityEditor.self) { Planet(gravity: 8.5, note: "other value") }
    #Editor("Two", using: GravityEditor.self) { Planet() }
    """,
]
private let registration = EditorRegistration.editor("Gravity", product: "GravityKit", type: "GravityEditor",
                                                       accepts: .type("Planet"))

@MainActor private func grant(_ lifetime: Duration = .seconds(60)) throws -> WasmEditorSession {
    let index = EditableSource(sources: fixture)
    let site = try #require(index.sites.first)
    return try WasmEditorSession(index: index, siteID: site.id, registration: registration,
                                 fields: ["gravity"], lifetime: lifetime)
}

private struct Snapshot: Decodable {
    let generation: String
    let fields: [String: String]
}

@MainActor @Test func guestCanOnlySetOneGrantedFieldAtTheSelectedSite() throws {
    let session = try grant()
    let snapshot = try session.snapshot()
    let input = try JSONDecoder().decode(Snapshot.self, from: snapshot)
    #expect(input.fields == ["gravity": "8.5"])
    #expect(!String(decoding: snapshot, as: UTF8.self).contains("note"))
    let reply = try JSONEncoder().encode(["generation": input.generation, "field": "gravity", "value": "9.0"])
    let change = try session.rewrite(reply, sources: fixture)
    #expect(change.path == "Sites.swift")
    #expect(change.source == fixture[change.path]?.replacingOccurrences(of: "8.5", with: "9.0"))
    #expect(throws: WasmEditorSession.Failure.consumed) { try session.rewrite(reply, sources: fixture) }
}

@MainActor @Test func malformedStaleAndUnauthorizedGuestMessagesDoNotProduceChanges() throws {
    let session = try grant()
    let snapshot = try JSONDecoder().decode(Snapshot.self, from: session.snapshot())
    let reply = ["generation": snapshot.generation, "field": "gravity", "value": "9.0"]
    for bytes in [Data(), Data([255]), Data("{}".utf8), Data("[]".utf8), Data(repeating: 1, count: 16_385)] {
        #expect(throws: WasmEditorSession.Failure.self) { try session.rewrite(bytes, sources: fixture) }
    }
    for (key, value) in [("path", "Sites.swift"), ("field", "note"), ("generation", "old")] {
        var other = reply
        other[key] = value
        let data = try JSONEncoder().encode(other)
        #expect(throws: WasmEditorSession.Failure.self) { try session.rewrite(data, sources: fixture) }
    }
    for value in ["NaN", "50", "9); print(1)", "computed()"] {
        var other = reply
        other["value"] = value
        let data = try JSONEncoder().encode(other)
        #expect(throws: EditableSource.Failure.invalidValue) { try session.rewrite(data, sources: fixture) }
    }
    let data = try JSONEncoder().encode(reply)
    let other = try grant()
    #expect(throws: WasmEditorSession.Failure.wrongGeneration) { try other.rewrite(data, sources: fixture) }
    #expect(throws: EditableSource.Failure.stale) { try session.rewrite(data, sources: [:]) }
    #expect(throws: EditableSource.Failure.stale) { try session.rewrite(data, sources: fixture, revisions: ["a": "b"]) }
}

@MainActor @Test func grantsExpireAndRequireSpecificRegistrations() async throws {
    let expired = try grant(.milliseconds(1))
    try await Task.sleep(for: .milliseconds(5))
    #expect(throws: WasmEditorSession.Failure.expired) { try expired.snapshot() }
    #expect(throws: WasmEditorSession.Failure.expired) { try expired.rewrite(Data(), sources: fixture) }
    let index = EditableSource(sources: fixture)
    let id = try #require(index.sites.first?.id)
    #expect(throws: WasmEditorSession.Failure.unknownEditor) {
        try WasmEditorSession(index: index, siteID: id, registration: .source, fields: ["gravity"])
    }
    #expect(throws: WasmEditorSession.Failure.invalidFields) {
        try WasmEditorSession(index: index, siteID: id, registration: registration, fields: ["missing"])
    }
}

@MainActor private func preview(_ lifetime: Duration = .seconds(60)) throws -> WasmEditorSession {
    let index = EditableSource(sources: fixture)
    let id = try #require(index.sites.first?.id)
    return try WasmEditorSession(index: index, siteID: id, registration: registration,
                                 fields: ["gravity"], lifetime: lifetime, mode: .preview)
}

@MainActor private func reply(_ session: WasmEditorSession, _ value: String, field: String = "gravity") throws -> Data {
    let input = try JSONDecoder().decode(Snapshot.self, from: session.snapshot())
    return try JSONEncoder().encode(["generation": input.generation, "field": field, "value": value])
}

@MainActor @Test func previewChecksEveryActionAndOnlyCommitsTheFinalReviewedReply() throws {
    let session = try preview()
    let deadline = session.deadline
    let first = try reply(session, "9")
    try session.stage(first)
    #expect(throws: WasmEditorSession.Failure.wrongGeneration) { try session.stage(first) }
    #expect(throws: WasmEditorSession.Failure.reviewRequired) { try session.rewrite(first, sources: fixture) }
    #expect(throws: WasmEditorSession.Failure.invalidFields) { try session.stage(reply(session, "9", field: "note")) }
    for invalid in ["NaN", "-1", "21", "makeValue()"] {
        #expect(throws: EditableSource.Failure.invalidValue) { try session.stage(reply(session, invalid)) }
    }
    let updated = try JSONDecoder().decode(Snapshot.self, from: session.snapshot())
    #expect(updated.fields == ["gravity": "9"])
    let final = try reply(session, "10")
    try session.stage(final)
    #expect(session.hasChanges && session.previewCount == 2)
    #expect(session.deadline == deadline)
    #expect(try session.finishPreview() == final)
    #expect(throws: WasmEditorSession.Failure.consumed) { try session.stage(final) }
    #expect(throws: WasmEditorSession.Failure.consumed) { try session.snapshot() }
    #expect(throws: WasmEditorSession.Failure.wrongGeneration) { try session.rewrite(first, sources: fixture) }
    let review = try session.proposal(final)
    #expect(review.field == "gravity" && review.previous == "8.5" && review.value == "10")
    var concurrent = fixture
    concurrent["Models/Planet.swift"]?.append("\n")
    #expect(throws: EditableSource.Failure.stale) { try session.rewrite(final, sources: concurrent) }
    #expect(throws: EditableSource.Failure.stale) {
        try session.rewrite(final, sources: fixture, revisions: ["Sites.swift": "undo"])
    }
    let change = try session.rewrite(final, sources: fixture)
    #expect(change.source == fixture["Sites.swift"]?.replacingOccurrences(of: "8.5", with: "10"))
    #expect(throws: WasmEditorSession.Failure.consumed) { try session.rewrite(final, sources: fixture) }
}

@MainActor @Test func previewIsOptInForOneFieldWithFiniteActionsAndDiscard() throws {
    let index = EditableSource(sources: fixture)
    let id = try #require(index.sites.first?.id)
    #expect(throws: WasmEditorSession.Failure.needsOneField) {
        try WasmEditorSession(index: index, siteID: id, registration: registration,
                              fields: ["gravity", "note"], mode: .preview)
    }
    let once = try grant()
    #expect(throws: WasmEditorSession.Failure.consumed) { try once.stage(reply(once, "9")) }
    let session = try preview()
    try session.stage(reply(session, "9"))
    try session.stage(reply(session, "8.5"))
    #expect(!session.hasChanges)
    #expect(throws: WasmEditorSession.Failure.noChanges) { try session.finishPreview() }
    for i in 2..<WasmEditorSession.actionLimit {
        try session.stage(reply(session, String(i % 10)))
    }
    #expect(throws: WasmEditorSession.Failure.consumed) { try session.snapshot() }
    #expect(throws: WasmEditorSession.Failure.consumed) { try session.stage(Data()) }
    let review = try session.finishPreview()
    session.cancel()
    #expect(!session.hasChanges)
    #expect(throws: WasmEditorSession.Failure.consumed) { try session.rewrite(review, sources: fixture) }
}

@MainActor @Test func previewExpiresEvenWhileReviewing() async throws {
    let session = try preview(.milliseconds(100))
    try session.stage(reply(session, "9"))
    let review = try session.finishPreview()
    try await Task.sleep(until: session.deadline, clock: .continuous)
    #expect(!session.hasChanges)
    #expect(throws: WasmEditorSession.Failure.expired) { try session.rewrite(review, sources: fixture) }
}

@Test func guestTextLimitCountsBytesAndAllowsJoinedScriptsWithoutDirectionControls() throws {
    let exact = String(repeating: "🎨", count: 1_024)
    #expect(WasmEditorSession.acceptsSingleLine(exact))
    #expect(!WasmEditorSession.acceptsSingleLine(exact + "a"))
    for invalid in ["line\nbreak", "\0", "\r", "\t", "\u{2028}", "\u{202E}", "\u{2066}"] {
        #expect(!WasmEditorSession.acceptsSingleLine(invalid))
    }
    let value = "\u{301}Cafe\u{301} · 東京 👩🏽‍🎨 می\u{200C}روم \"\u{301} \\\u{301}"
    #expect(WasmEditorSession.acceptsSingleLine(value))
    let index = EditableSource(sources: fixture)
    let site = try #require(index.sites.first)
    let change = try index.rewrite(.setOverride(value), site: site.id, field: "note", sources: fixture)
    #expect(change.source.contains("\\\"\u{301} \\\\\u{301}"))
    var next = fixture
    next[change.path] = change.source
    let fields = try #require(EditableSource(sources: next).sites.first?.fields)
    #expect(fields.first { $0.name == "note" }?.value.utf8.elementsEqual(value.utf8) == true)
}
