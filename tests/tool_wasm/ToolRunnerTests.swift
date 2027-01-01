import Dispatch
import Foundation
import ShakerEditorDescription
@_spi(ToolScheduling) import ShakerToolRunner
import ShakerWorkspace
import Synchronization
import Testing

/// A tiny untrusted value module. The three function exports match the
/// documented ABI unless this case explicitly changes one. The fixture
/// has no imports and cannot observe a file or the surrounding process.
private enum Provider: CaseIterable, Sendable {
    case echoesRequest, badSignature, allocationFailed, resultTooLarge
    case unboundedMemory, excessiveMemory, traps, neverFinishes

    var bytes: Data {
        func counted(_ items: [UInt8]) -> [UInt8] { [UInt8(items.count)] + items }
        func export(_ name: String, kind: UInt8, index: UInt8) -> [UInt8] {
            counted(Array(name.utf8)) + [kind, index]
        }
        var bytes: [UInt8] = [0, 97, 115, 109, 1, 0, 0, 0]
        func section(_ index: UInt8, _ content: [UInt8]) {
            bytes.append(index)
            bytes += counted(content)
        }
        // () -> (), (i32) -> i32, (i32, i32, i32) -> i32.
        section(1, [3, 96, 0, 0, 96, 1, 127, 1, 127, 96, 3, 127, 127, 127, 1, 127])
        section(3, [3, 0, 1, self == .badSignature ? 1 : 2])
        switch self {
        case .unboundedMemory: section(5, [1, 0, 66])
        case .excessiveMemory: section(5, [1, 1, 66, 129, 16]) // 2,049 pages
        default: section(5, [1, 1, 66, 66])
        }
        var exports: [UInt8] = [4]
        exports += export("memory", kind: 2, index: 0)
        exports += export("_initialize", kind: 0, index: 0)
        exports += export("shaker_tool_alloc", kind: 0, index: 1)
        exports += export("shaker_tool_call", kind: 0, index: 2)
        section(7, exports)
        let process: [UInt8] = switch self {
        case .neverFinishes: [3, 64, 12, 0, 11, 65, 0] // loop, branch to loop
        case .traps: [0]
        case .resultTooLarge: [65, 127] // return -1
        case .badSignature: [32, 0]
        default: [32, 1] // return input length, leaving the request in place
        }
        var bodies: [UInt8] = [3]
        bodies += counted([0, 11])
        bodies += counted([0, 65, self == .allocationFailed ? 0 : 1, 11])
        bodies += counted([0] + process + [11])
        section(10, bodies)
        return Data(bytes)
    }

    static func entry(_ name: String = "Provider") throws -> ToolCatalog.Entry {
        let item = ToolRegistration.tool("Test", product: "Example", type: name, input: "String", output: "String")
        let catalog = ToolCatalog(configuration: EditorConfiguration(editors: [.source], tools: [item]))
        return try #require(catalog.entries.first)
    }
}

@Test private func boundedProvidersFailClosedAndReleaseTheInterpreter() async throws {
    let runner = ToolRunner()
    let entry = try Provider.entry()
    for test in Provider.allCases {
        let module = try ToolModule(entry: entry, data: test.bytes)
        await #expect(throws: ToolModule.Failure.refused) { try await runner.inspect(module: module, entry: entry) }
    }
}

@Test private func aModuleCannotMoveToAnotherRegistration() async throws {
    let runner = ToolRunner()
    let original = try Provider.entry()
    let other = try Provider.entry("Other")
    let module = try ToolModule(entry: original, data: Provider.neverFinishes.bytes)
    let request = try ToolRequest(entry: other, input: Data("Example".utf8))
    await #expect(throws: ToolModule.Failure.changed) { try await runner.process(module: module, request: request) }
    let job = Task { try await runner.inspect(module: module, entry: original) }
    job.cancel()
    await #expect(throws: CancellationError.self) { try await job.value }
}

@Test private func workerAndWatchdogRunOutsideSwiftTasks() async throws {
    let worker = ToolWorker()
    let events = Mutex<[String]>([])
    let interrupted = DispatchSemaphore(value: 0)
    await #expect(throws: ToolModule.Failure.timedOut) {
        try await worker.run(milliseconds: 250) { call in
            let inTask = withUnsafeCurrentTask { $0 != nil }
            events.withLock { $0.append(inTask ? "blocked task" : "started") }
            try call.onInterrupt {
                let inTask = withUnsafeCurrentTask { $0 != nil }
                events.withLock { $0.append(inTask ? "timer task" : "deadline") }
                interrupted.signal()
            }
            // Simulate an ongoing synchronous guest. Bound the wait so a
            // regression cannot hang the test process.
            if interrupted.wait(timeout: .now() + 3) == .timedOut {
                events.withLock { $0.append("missed interrupt") }
            }
            events.withLock { $0.append("exited") }
            return Data([1])
        }
    }
    let fresh = try await worker.run { _ in Data([2]) }
    #expect(fresh == Data([2]))
    #expect(events.withLock { $0 } == ["started", "deadline", "exited"])
}

@Test private func expirationSkipsQueuedWorkAndCancellationInterruptsTheCurrentGuest() async throws {
    let worker = ToolWorker()
    let events = Mutex<[String]>([])
    let interrupted = DispatchSemaphore(value: 0)
    let (started, signal) = AsyncStream<Void>.makeStream()
    let first = Task {
        defer { signal.finish() }
        return try await worker.run { call in
            try call.onInterrupt {
                events.withLock { $0.append("cancelled") }
                interrupted.signal()
            }
            signal.yield()
            if interrupted.wait(timeout: .now() + 3) == .timedOut {
                events.withLock { $0.append("missed cancellation") }
            }
            events.withLock { $0.append("exited") }
            return Data([1])
        }
    }
    defer { first.cancel() }
    var listener = started.makeAsyncIterator()
    try #require(await listener.next() != nil)
    await #expect(throws: ToolModule.Failure.timedOut) {
        try await worker.run(milliseconds: 50) { _ in
            events.withLock { $0.append("expired call entered the guest") }
            return Data([2])
        }
    }
    first.cancel()
    await #expect(throws: CancellationError.self) { try await first.value }
    let fresh = try await worker.run { _ in Data([3]) }
    #expect(fresh == Data([3]))
    #expect(events.withLock { $0 } == ["cancelled", "exited"])
}
