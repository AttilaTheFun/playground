#if os(WASI) || (canImport(WasmKit) && canImport(IsomerSwiftUI) && canImport(ShakerWorkspace))
import Foundation

enum GuestEditorFault: LocalizedError {
    case unsupportedImport(String), unexpectedExport(String), declined, badReply, badTree, oversized, noChange

    var errorDescription: String? {
        switch self {
        case .unsupportedImport: "This editor requires services unavailable in the isolated host."
        case .unexpectedExport: "This file lacks a compatible editor entry point."
        case .declined: "The editor couldn’t use those values. Check the file and select only fields this editor supports."
        case .badReply: "The editor returned an invalid message."
        case .badTree: "The editor did not provide a supported control panel."
        case .oversized: "The editor exceeds the host’s resource limits."
        case .noChange: "The control did not propose a change. Check its field permissions."
        }
    }
}

#endif

#if canImport(WasmKit) && canImport(IsomerSwiftUI) && canImport(ShakerWorkspace)
import ShakerWorkspace
@_spi(Fuzzing) import WasmKit

/// The interpreter never leaves its actor. The shell receives a limited panel
/// and one reply. A new draft needs a new review and a fresh interpreter.
actor GuestEditorRuntime {
    private var guest: GuestEditorInterpreter?
    private var panel: [GuestEditorControl] = []
    private let deadline: ContinuousClock.Instant

    init(deadline: ContinuousClock.Instant = .now + .seconds(300)) {
        self.deadline = deadline
    }

    private func checkLifetime() throws {
        try Task.checkCancellation()
        guard .now < deadline else { throw WasmEditorSession.Failure.expired }
    }

    func start(_ artifact: GuestEditorArtifact, snapshot: Data) throws -> [GuestEditorControl] {
        guard guest == nil, snapshot.count <= 65_536 else { throw GuestEditorFault.badReply }
        try checkLifetime()
        do {
            let module = try parseWasm(bytes: Array(artifact.data))
            try checkLifetime()
            let instance = try GuestEditorInterpreter(module: module, deadline: deadline)
            let controls = try instance.start(snapshot: snapshot)
            try checkLifetime()
            panel = controls
            guest = instance
            return panel
        } catch {
            try checkLifetime()
            throw error
        }
    }

    func activate(_ control: GuestEditorControl, fraction: Double? = nil, text: String? = nil) throws -> Data {
        guard let guest, panel.contains(where: { $0.allows(control) }) else { throw GuestEditorFault.badTree }
        self.guest = nil
        panel = []
        try checkLifetime()
        do {
            let event = try control.event(fraction: fraction, text: text)
            let reply = try guest.event(id: event.id, value: event.value)
            try checkLifetime()
            return reply
        } catch {
            try checkLifetime()
            throw error
        }
    }
}

private final class GuestEditorLimits: ResourceLimiter {
    func limitMemoryGrowth(to desired: Int) throws -> Bool { desired <= 128 * 1024 * 1024 }
    func limitTableGrowth(to desired: Int) throws -> Bool { desired <= 200_000 }
}

/// No preopened directories, file descriptors, environment variables,
/// clipboard, network or service bindings.
private final class GuestEditorInterpreter {
    private let store: Store
    private let instance: Instance
    private let memory: Memory
    private let captures: Captures
    private let deadline: ContinuousClock.Instant

    init(module: Module, deadline: ContinuousClock.Instant) throws {
        self.deadline = deadline
        let engine = Engine(configuration: EngineConfiguration(fuelMetering: true, epochInterruption: true))
        let store = Store(engine: engine)
        self.store = store
        store.resourceLimiter = GuestEditorLimits()
        store.fuel = Fuel(remaining: 250_000_000)
        let timer = try Self.timeout(store, deadline: deadline)
        defer { timer.cancel() }
        var imports = Imports()
        let captures = Captures()
        self.captures = captures
        for item in module.imports {
            guard case let .function(index) = item.descriptor, let type = module.functionType(at: index),
                  ["iso_hot", "swift_ffi", "wasi_snapshot_preview1"].contains(item.module) else {
                throw GuestEditorFault.unsupportedImport(item.name)
            }
            if ["render_tree", "random_get", "environ_sizes_get", "args_sizes_get"].contains(item.name) {
                guard type.parameters.count == (item.name == "render_tree" ? 4 : 2),
                      type.parameters.allSatisfy({ $0 == .i32 }) else { throw GuestEditorFault.unsupportedImport(item.name) }
            }
            imports.define(module: item.module, name: item.name, Function(store: store, type: type) { caller, args in
                try captures.call(item.module, item.name, caller: caller, args: args)
            })
        }
        instance = try module.instantiate(store: store, imports: imports)
        guard let memory = instance.exports[memory: "memory"] else { throw GuestEditorFault.badReply }
        self.memory = memory
        try call("_initialize")
    }

    private final class Captures {
        var frames: [[UInt8]] = []

        func call(_ module: String, _ name: String, caller: borrowing Caller, args: [Value]) throws -> [Value] {
            guard case .memory(let memory) = caller.instance?.export("memory") else { throw GuestEditorFault.badReply }
            switch (module, name) {
            case ("iso_hot", "render_tree") where args.count >= 2:
                let count = Int(args[1].i32)
                guard frames.count < 8, count <= 262_144 else { throw GuestEditorFault.oversized }
                frames.append(try memory.withUnsafeBufferPointer(offset: UInt(args[0].i32), count: count) { Array($0) })
                return []
            case ("iso_hot", "schedule_render"), ("iso_hot", "log"): return []
            case ("iso_hot", "epoch_millis"): return [.f64((Date().timeIntervalSince1970 * 1000).bitPattern)]
            case ("iso_hot", "host_value"): return [.i32(.max)]
            case ("swift_ffi", "dependency_get"): return [.i64(0)]
            case ("swift_ffi", "foreign_release"): return []
            case ("wasi_snapshot_preview1", "random_get") where args.count == 2:
                guard args[1].i32 <= 4096 else { throw GuestEditorFault.oversized }
                try memory.withUnsafeMutableBufferPointer(offset: UInt(args[0].i32), count: Int(args[1].i32)) { buffer in
                    for i in buffer.indices { buffer[i] = UInt8.random(in: 0...255) }
                }
                return [.i32(0)]
            case ("wasi_snapshot_preview1", "environ_sizes_get"), ("wasi_snapshot_preview1", "args_sizes_get"):
                for arg in args {
                    try memory.withUnsafeMutableBufferPointer(offset: UInt(arg.i32), count: 4) {
                        $0.storeBytes(of: UInt32(0), as: UInt32.self)
                    }
                }
                return [.i32(0)]
            case ("wasi_snapshot_preview1", "environ_get"), ("wasi_snapshot_preview1", "args_get"): return [.i32(0)]
            case ("wasi_snapshot_preview1", "fd_prestat_get"): return [.i32(8)]
            case ("wasi_snapshot_preview1", "proc_exit"): throw GuestEditorFault.badReply
            case ("wasi_snapshot_preview1", _): return [.i32(52)]
            default: throw GuestEditorFault.unsupportedImport(module + "." + name)
            }
        }
    }

    @discardableResult private func call(_ name: String, _ args: [Value] = []) throws -> [Value] {
        try Task.checkCancellation()
        guard .now < deadline else { throw WasmEditorSession.Failure.expired }
        let hasResult = ["iso_hot_alloc", "shaker_editor_load", "shaker_editor_change"].contains(name)
        guard let fn = instance.exports[function: name], fn.type.results == (hasResult ? [.i32] : [])
        else { throw GuestEditorFault.unexpectedExport(name) }
        return try fn.invoke(args)
    }

    /// The grant's absolute deadline includes idle time, every interpreter
    /// and the final review. Each execution also gets at most ten seconds.
    private static func timeout(_ store: Store, deadline: ContinuousClock.Instant) throws -> Task<Void, Never> {
        try Task.checkCancellation()
        guard .now < deadline else { throw WasmEditorSession.Failure.expired }
        let end = min(deadline, .now + .seconds(10))
        store.setEpochDeadline(ticksBeyondCurrent: 1)
        let ticker = store.engine.epochTicker
        return Task.detached {
            do { try await Task.sleep(until: end, clock: .continuous) } catch { return }
            ticker.increment()
        }
    }

    private func scratch<T>(_ action: (UInt32) throws -> T) throws -> T {
        let timer = try Self.timeout(store, deadline: deadline)
        defer { timer.cancel() }
        guard let ptr = try call("iso_hot_alloc", [.i32(65_536)]).first?.i32, ptr != 0 else {
            throw GuestEditorFault.badReply
        }
        defer { _ = try? call("iso_hot_free", [.i32(ptr)]) }
        return try action(ptr)
    }

    private func upload(_ data: Data, at offset: UInt32) throws -> [Value] {
        guard data.count <= 65_536 else { throw GuestEditorFault.oversized }
        try memory.withUnsafeMutableBufferPointer(offset: UInt(offset), count: data.count) {
            $0.copyBytes(from: data)
        }
        return [.i32(offset), .i32(UInt32(data.count))]
    }

    func start(snapshot: Data) throws -> [GuestEditorControl] {
        try scratch { ptr in
            let accepted = try call("shaker_editor_load", upload(snapshot, at: ptr)).first?.i32
            if accepted == 0 { throw GuestEditorFault.declined }
            guard accepted == 1 else { throw GuestEditorFault.badReply }
            try call("iso_hot_start", [.f64(380.0.bitPattern), .f64(260.0.bitPattern)])
            try call("iso_hot_render")
            guard let frame = captures.frames.first,
                  try call("shaker_editor_change", [.i32(ptr), .i32(16_384)]).first?.i32 == 0
            else { throw GuestEditorFault.badTree }
            return try GuestEditorControl.panel(frame)
        }
    }

    func event(id: String, value: String) throws -> Data {
        try scratch { ptr in
            guard ptr < UInt32.max - 65_536 else { throw GuestEditorFault.badReply }
            let identifier = try upload(Data(id.utf8), at: ptr)
            let payload = try upload(Data(value.utf8), at: ptr + 4096)
            try call("iso_hot_event", identifier + payload)
            let reply = try call("shaker_editor_change", [.i32(ptr), .i32(16_384)])
            guard let count = reply.first?.i32, count <= 16_384 else { throw GuestEditorFault.badReply }
            guard count > 0 else { throw GuestEditorFault.noChange }
            return try memory.withUnsafeBufferPointer(offset: UInt(ptr), count: Int(count)) { Data($0) }
        }
    }
}
#endif
