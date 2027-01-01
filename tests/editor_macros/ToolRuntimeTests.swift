import Foundation
import ShakerEditor
import ShakerEditorDescription
import Testing
#if canImport(SwiftUI)
import SwiftUI
#endif

private nonisolated struct Amplify: Tool, EditableModel, Sendable {
    var amount: Double = 1
    var repeats: Int = 1
    var mute = false
    var label = "A"
    var privateValue = 17

    static var editableFields: [any EditableField<Amplify>] {
        [
            EditableProperty("amount", keyPath: \Self.amount, defaultValue: 1.0, range: 0...4),
            EditableProperty("repeats", keyPath: \Self.repeats, defaultValue: 1, range: 1...8),
            EditableProperty("mute", keyPath: \Self.mute, defaultValue: false),
            EditableProperty("label", keyPath: \Self.label, defaultValue: "A", label: "Track")
        ]
    }

    func process(input: Int) async throws -> Double {
        ToolProgress.report(0.25)
        ToolProgress.report(.nan)
        ToolProgress.report(2)
        return mute ? 0 : amount * Double(input)
    }
}

private nonisolated struct Suffix: PortableTool {
    var suffix = "!"
    static var editableFields: [any EditableField<Suffix>] {
        [EditableProperty("suffix", keyPath: \Self.suffix, defaultValue: "!")]
    }
    func process(input: String) -> String { input + suffix }
}

@Test func portableToolChecksProfilesBeforeGrantingAValue() throws {
    let id = "Writing.Suffix"
    let endpoint = ToolEndpoint(id: id, initial: Suffix())
    let inspection = try ToolMessage(action: .inspect, id: id, type: "String")
    let schema = try endpoint.respond(to: inspection.encoded(), decode: { _ in
        Issue.record("Schema discovery touched the input")
        return ""
    }, encode: { _ in Data() })
    #expect(try inspection.response(schema).fields == Suffix.toolSettings())
    let first = try ToolMessage(action: .process, id: id, type: "String",
                                values: ["suffix":"🌙"], payload: Data("Luna".utf8))
    let output = try endpoint.respond(to: first.encoded(), decode: { String(decoding: $0, as: UTF8.self) },
                                      encode: { Data($0.utf8) })
    #expect(try first.response(output).payload == Data("Luna🌙".utf8))
    let later = try ToolMessage(action: .process, id: id, type: "String", payload: Data("Luna".utf8))
    #expect(throws: ToolMessage.Failure.wrongGeneration) { try later.response(output) }
    for bad in [
        try ToolMessage(action: .process, id: id, type: "PCMBuffer"),
        try ToolMessage(action: .process, id: "Other.Suffix", type: "String"),
        try ToolMessage(action: .process, id: id, type: "String", values: ["text":"Hello"])
    ] {
        #expect(throws: (any Error).self) {
            try endpoint.respond(to: bad.encoded(), decode: { _ in
                Issue.record("Used a mismatched request")
                return ""
            }, encode: { _ in Data() })
        }
    }
}

@Test func portableMessagesKeepBinaryPayloadsBoundedAndUnambiguous() throws {
    let input = Data([0, 0xff, 0xef, 0xc8])
    let request = try ToolMessage(action: .process, id: "Paint.Tint", type: "RGBImage", payload: input)
    let encoded = try request.encoded()
    #expect(try ToolMessage(data: encoded).payload == input)
    #expect(throws: ToolMessage.Failure.malformed) { try ToolMessage(data: Data(encoded.dropLast())) }
    #expect(throws: ToolMessage.Failure.malformed) { try ToolMessage(data: encoded + Data([0])) }
    #expect(throws: ToolMessage.Failure.malformed) { try ToolMessage(data: Data(repeating: 255, count: 8)) }
    #expect(throws: ToolMessage.Failure.malformed) { try request.reply(fields: []) }
    #expect(throws: ToolMessage.Failure.tooLarge) {
        try request.reply(payload: Data(count: ToolMessage.valueLimit + 1))
    }
}

@Test func typedToolConfigurationPreservesOrderAndCopiesOnlyDeclaredSettings() async throws {
    let original = Amplify()
    let fields = try Amplify.toolSettings()
    #expect(fields.map(\.label) == ["Amount", "Repeats", "Mute", "Track"])
    let custom = try original.configured(with: ["amount": "2.75", "label": "A🎙", "mute": "false"])
    #expect(try custom.toolValues()["label"] == "A🎙")
    #expect(custom.privateValue == original.privateValue)
    #expect(custom.repeats == 1)
    #expect(try await custom.process(input: 4) == 11)
    #expect(try await original.process(input: 4) == 4)
    for bad in [["mute": "0"], ["amount": "1e309"], ["repeats": "1.5"], ["amount": "5"],
                ["privateValue": "0"], ["label": "x\ny"], ["label": String(repeating: "x", count: 4_097)]] {
        #expect(throws: ToolSetting.Failure.self) { try original.configured(with: bad) }
    }
}

@Test func toolRegistrationChecksTheInputAndResultEvenForLinkedPackages() async throws {
    let item = ToolRegistration.tool("Scale", product: "Mix", type: "Amplify", input: "Int", output: "Double")
    var registry = ToolRegistry()
    try registry.register(item, tool: Amplify(amount: 2))
    #expect(registry.tool(id: item.id, as: Amplify.self)?.amount == 2)
    #expect(throws: ToolRegistry.Failure.duplicate) { try registry.register(item, tool: Amplify()) }
    #expect(try await registry.process(id: item.id, input: 3, as: Double.self) == 6)
    await #expect(throws: ToolRegistry.Failure.signature) {
        try await registry.process(id: item.id, input: "3", as: Double.self)
    }
    await #expect(throws: ToolRegistry.Failure.signature) {
        try await registry.process(id: item.id, input: 3, as: Int.self)
    }
    #expect(throws: ToolRegistry.Failure.signature) {
        try registry.register(.tool("Test", product: "Mix", type: "Amplify", input: "String", output: "Double"),
                              tool: Amplify())
    }
}

@Test func backgroundPreviewForwardsScopedProgressAndCallerCancellation() async throws {
    let (stream, sink) = AsyncStream<Double>.makeStream()
    let output = try await Amplify().preview(input: 9) { sink.yield($0) }
    ToolProgress.report(0.75)
    sink.finish()
    var fractions: [Double] = []
    for await step in stream { fractions.append(step) }
    #expect(fractions == [0.25, 1])
    #expect(output == 9)

    let (entered, announce) = AsyncStream<Void>.makeStream()
    let (release, resume) = AsyncStream<Void>.makeStream()
    nonisolated struct Slow: Tool, Sendable {
        let announce: AsyncStream<Void>.Continuation
        func process(input: AsyncStream<Void>) async throws -> Int {
            announce.yield()
            for await _ in input { break }
            return 11
        }
    }
    let task = Task { try await Slow(announce: announce).preview(input: release) }
    for await _ in entered { break }
    task.cancel()
    resume.finish()
    await #expect(throws: CancellationError.self) { try await task.value }
}

@Test @MainActor func environmentIsScopedToOneToolAndReadyOutput() throws {
    var calls = [String]()
    var configured = Amplify()
    let binding = EditorBinding(get: { configured }, set: { configured = $0 })
    let context = ToolContext(tool: binding, input: 4, output: 11, progress: 1,
                              onRun: { calls.append("run") }, onCancel: { calls.append("cancel") },
                              onApply: { calls.append("apply") })
    #expect(context.input(for: Amplify.self) == 4)
    #expect(context.output(for: Amplify.self) == 11)
    context.configuration(for: Amplify.self)?.amount.wrappedValue = 2.5
    #expect(configured.amount == 2.5)
    nonisolated struct Other: Tool {
        func process(input: Int) async throws -> Double { Double(input) }
    }
    #expect(context.input(for: Other.self) == nil)
    #expect(context.output(for: Other.self) == nil)
    #expect(context.configuration(for: Other.self) == nil)
    context.apply()
    context.run()
    context.cancel()
    let loading = ToolContext(tool: binding, input: 5, output: nil, isRunning: true,
                              onRun: {}, onCancel: {}, onApply: { calls.append("too early") })
    loading.apply()
    #expect(calls == ["apply", "run", "cancel"])
    #if canImport(SwiftUI)
    _ = ToolPanel(tool: binding, input: 1, revision: 3,
                  inputPreview: { Text(String($0)) }, outputPreview: { Text(String($0)) }) { _ in }.body
    _ = ToolPanel(tool: binding, input: 1, revision: 4, preview: { input, result in
        VStack {
            Text(String(input))
            if let result { Text(String(result)) }
        }
    }) { _ in }.body
    #endif
}

@Test(.timeLimit(.minutes(1))) @MainActor func progressBurstsKeepOnlyTheLatestPendingValue() async {
    let runner = ToolPreview<Amplify>()
    let (finish, done) = AsyncStream<Void>.makeStream()
    var progress = [Double]()
    var outputs = [Double]()
    await runner.run(Amplify(), input: 1, process: { _, _, report in
        // A burst while the UI is busy can wake a reader once, and leave
        // one new value buffered. It must never queue a task per report.
        await MainActor.run {
            for i in 0...10_000 { report(Double(i) / 10_000) }
            report(.nan)
        }
        for await _ in finish { break }
        return 7
    }) { phase in
        switch phase {
        case .ready(let result): outputs.append(result)
        case .running(let fraction?):
            progress.append(fraction)
            if fraction == 1 { done.finish() }
        default: break
        }
    }.value
    #expect(progress.last == 1)
    #expect(progress.count <= 2)
    #expect(outputs == [7])
}

@Test @MainActor func supersededPreviewsCannotPublishEvenIfTheyIgnoreCancellation() async throws {
    let (entered, announce) = AsyncStream<Void>.makeStream()
    let (held, release) = AsyncStream<Void>.makeStream()
    let runner = ToolPreview<Amplify>()
    var results = [Double]()
    let receive: @MainActor @Sendable (ToolPreview<Amplify>.Phase) -> Void = {
        if case .ready(let output) = $0 { results.append(output) }
    }
    let old = runner.run(Amplify(), input: 1, process: { _, _, progress in
        let blocker = Task.detached {
            announce.yield()
            for await _ in held { break }
        }
        await blocker.value
        progress(1)
        return 1
    }, receive: receive)
    for await _ in entered { break }
    await runner.run(Amplify(), input: 2, receive: receive).value
    release.finish()
    await old.value
    #expect(results == [2])
    let pending = runner.run(Amplify(), input: 3, debounce: .seconds(1), receive: receive)
    runner.cancel()
    await pending.value
    #expect(results == [2])
}
