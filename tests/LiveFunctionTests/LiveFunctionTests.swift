import Foundation
import ShakerMCP
import ShakerWorkspace
import Testing

private var worker: URL {
    let env = ProcessInfo.processInfo.environment
    if let src = env["TEST_SRCDIR"], let root = env["TEST_WORKSPACE"] {
        return URL(fileURLWithPath: src).appendingPathComponent(root).appendingPathComponent("live_function_worker")
    }
    return Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("live_function_worker")
}

private let surface = SIMD4<Float>(5, 9, 1, 0)
private let flight = SIMD4<Float>(8, 4, 1, 1)
private let spec = LiveFunctionSpec(name: "gravityV1", range: -12...12, samples: [surface, flight])
private let signature = "public func gravityV1(_ speed: Float, _ gravity: Float, _ energy: Float, _ airborne: Float) -> Float "
private let original = signature + "{ return 0 }"
private let burst = signature + "{ return energy * airborne * 4.0 }"

@MainActor @Test func desktopDraftControlsTheRunningFunction() async throws {
    let live = LiveFunctionEditor(executable: worker, spec: spec)
    var draft = SourceDraft(original)
    let file = URL(fileURLWithPath: "/fixture/Gravity.swift")
    let editor = EditorConnection(file: file, read: { draft }, write: { draft = $0 })
    let first = try editor.inspect()
    await live.update(draft) { true }
    #expect(live.diagnostic.isEmpty)
    #expect(live.samples == [0, 0])
    let changed = try editor.replace(burst, revision: first.revision)
    #expect(!draft.isTyping)
    await live.update(draft) { true }
    #expect(live.revision == changed.revision)
    #expect(live.samples == [0, 4])
    let report = live.report(for: changed.revision)
    #expect(try #require(report.prepareMS) >= #require(report.compileMS))
    #expect(live.evaluate(SIMD4(5, 9, 0.75, 1)) == 3)
    #expect(throws: EditorConnection.Failure.self) { try editor.replace(original, revision: first.revision) }
    draft.undo()
    #expect(!draft.isTyping)
    await live.update(draft) { true }
    #expect(try editor.inspect().source == original)
    #expect(live.evaluate(flight) == 0)
    draft.redo()
    await live.update(draft) { true }
    #expect(live.evaluate(flight) == 4)
    let revision = live.revision
    // Simulate a file switch while the compiler is responding.
    var checks = 0
    await live.update(SourceDraft(original)) { checks += 1; return checks == 1 }
    #expect(checks == 2 && live.revision == revision)
    #expect(live.evaluate(flight) == 4)
}

@MainActor @Test func invalidCandidatesAndAnUnexpectedRuntimeValueKeepThePreviousFunction() async {
    let live = LiveFunctionEditor(executable: worker, spec: spec)
    let good = SourceDraft(burst)
    await live.update(good) { true }
    for code in [
        "public func gravityV1(_ x: Float) -> Float { return x }",
        signature + "{ return }",
        signature + "{ return 13 }",
        signature + "{ return 1.0 / airborne }",
        signature + "{ var i: Float = speed; while i < 20000.0 { i = i + 1.0 }; return i }",
    ] {
        await live.update(SourceDraft(code)) { true }
        #expect(!live.diagnostic.isEmpty)
        if code.contains("while") { #expect(live.diagnostic.contains("512 steps")) }
        if code.contains("1.0 /") { #expect(live.diagnostic.contains("non-finite")) }
        #expect(live.revision == good.revision)
        #expect(live.evaluate(flight) == 4)
    }
    let conditional = SourceDraft(signature + "{ return speed }")
    await live.update(conditional) { true }
    #expect(live.revision == conditional.revision && live.diagnostic.isEmpty)
    #expect(live.evaluate(SIMD4(20, 4, 1, 1)) == 4)
    #expect(live.revision == good.revision && !live.diagnostic.isEmpty)
    #expect(live.evaluate(flight) == 4)
}

@MainActor @Test func previewActivityCountsOnlyRealCallsInThisAttachmentAndGeneration() async throws {
    let live = LiveFunctionEditor(executable: worker, spec: spec)
    let good = SourceDraft(burst)
    let first = live.reader()
    await live.update(good) { true }
    #expect(first(good.revision)?.calls == 0)
    #expect(first(good.revision)?.lastValue == nil)
    #expect(live.evaluate(surface) == 0)
    #expect(live.evaluate(flight) == 4)
    let broken = SourceDraft("public func broken(")
    await live.update(broken) { true }
    let retained = try #require(first(broken.revision))
    #expect(retained.calls == 2 && retained.lastValue == 4 && retained.installed == good.revision)
    let second = live.reader()
    #expect(first(good.revision) == nil)
    #expect(second(good.revision)?.calls == 0)
    #expect(live.evaluate(flight) == 4)
    let next = SourceDraft(original)
    await live.update(next) { true }
    #expect(second(next.revision)?.calls == 0)
    #expect(second(next.revision)?.lastValue == nil)
}

@MainActor @Test func returningToInstalledSourceSupersedesCompilationWithoutRestarting() async {
    let live = LiveFunctionEditor(executable: worker, spec: spec)
    let current = SourceDraft(burst)
    let status = live.reader()
    await live.update(current) { true }
    #expect(live.evaluate(flight) == 4)
    var returning: Task<Void, Never>?
    await live.update(SourceDraft(original)) {
        if returning == nil {
            returning = Task { @MainActor in await live.update(current) { true } }
        }
        return true
    }
    await returning?.value
    #expect(!live.compiling)
    #expect(live.revision == current.revision)
    #expect(status(current.revision)?.calls == 1)
    #expect(live.evaluate(flight) == 4)
}

#if os(Linux)
@Test func closedWorkerInputReturnsAnErrorWithoutTerminatingTheEditor() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let link = directory.appendingPathComponent("closed")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: worker)
    let host = Process()
    host.executableURL = worker
    host.arguments = ["check-closed", link.path]
    try host.run()
    host.waitUntilExit()
    #expect(host.terminationReason == .exit)
    #expect(host.terminationStatus == 0)
}
#endif

@Test func stalledCallHasADeadline() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let link = directory.appendingPathComponent("stall")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: worker)
    let live = try LiveFunction(executable: link)
    let start = ContinuousClock.now
    #expect(throws: (any Error).self) { try live.call(flight, within: spec.range) }
    #expect(ContinuousClock.now - start < .milliseconds(150))
}

@MainActor @Test func returnToSameDraftPreservesUndoButANewBaseDoesNot() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = directory.appendingPathComponent("Gravity.swift")
    try Data(original.utf8).write(to: path)
    var file = try ProjectFile(opening: path)
    var draft = SourceDraft(original)
    draft.type(burst)
    #expect(draft.isTyping)
    file.draft = Data(burst.utf8)
    let live = LiveFunctionEditor(executable: worker, spec: spec)
    live.retain(file, draft: draft)
    var restored = try #require(live.restore(file))
    restored.undo()
    #expect(restored.text == original)
    live.retain(file, draft: draft)
    try file.draft.write(to: path)
    #expect(try live.restore(ProjectFile(opening: path)) == nil)
}

@MainActor @Test func supersededCandidateCannotReplaceTheRunningGeneration() async {
    let live = LiveFunctionEditor(executable: worker, spec: spec)
    let stable = SourceDraft(burst)
    await live.update(stable) { true }
    // Queue the newest edit before the earlier compilation leaves the
    // main actor. It must supersede that compilation even though it fails.
    var newest: Task<Void, Never>?
    await live.update(SourceDraft(original)) {
        if newest == nil {
            newest = Task { @MainActor in
                await live.update(SourceDraft("public func broken(")) { true }
            }
        }
        return true
    }
    await newest?.value
    #expect(!live.diagnostic.isEmpty)
    #expect(live.revision == stable.revision)
    #expect(live.evaluate(flight) == 4)
    #expect(live.report(for: stable.revision).diagnostic == nil)
}
