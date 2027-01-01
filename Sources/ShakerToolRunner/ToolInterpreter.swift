#if canImport(WasmKit) && !os(WASI)
import Foundation
import ShakerEditorDescription
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif
@_spi(Fuzzing) import WasmKit

/// A process has no access to file descriptors, application objects or
/// project services. Each run owns its engine, fuel, deadline and memory.
enum ToolInterpreter {
    private typealias Failure = ToolModule.Failure

    private final class Limits: ResourceLimiter {
        func limitMemoryGrowth(to desired: Int) throws -> Bool { desired <= 128 * 1024 * 1024 }
        func limitTableGrowth(to desired: Int) throws -> Bool { desired <= 200_000 }
    }

    static func invoke(module: Data, input: Data, inspecting: Bool) async throws -> Data {
        let deadline = ContinuousClock.now + .seconds(10)
        let engine = Engine(configuration: EngineConfiguration(fuelMetering: true, epochInterruption: true))
        let ticker = engine.epochTicker
        let timer = Task.detached {
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            ticker.increment()
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            do {
                let result = try call(engine: engine, bytes: module, input: input, inspecting: inspecting,
                                      deadline: deadline)
                try Task.checkCancellation()
                guard .now < deadline else { throw Failure.timedOut }
                return result
            } catch {
                try Task.checkCancellation()
                guard .now < deadline else { throw Failure.timedOut }
                throw Failure.refused
            }
        } onCancel: {
            ticker.increment()
        }
    }

    private static func call(engine: Engine, bytes: Data, input: Data, inspecting: Bool,
                             deadline: ContinuousClock.Instant) throws -> Data {
        let store = Store(engine: engine)
        store.resourceLimiter = Limits()
        // Discovering up to 32 settings needs considerably less work than
        // decoding, transforming and re-encoding a complete image or WAV.
        store.fuel = Fuel(remaining: inspecting ? 250_000_000 : 1_500_000_000)
        store.setEpochDeadline(ticksBeyondCurrent: 1)
        try Task.checkCancellation()
        let binary = Array(bytes)
        try checkSections(binary)
        let module = try parseWasm(bytes: binary)
        var imports = Imports()
        for item in module.imports {
            let namespace = item.module, name = item.name
            guard case let .function(index) = item.descriptor, let type = module.functionType(at: index) else {
                throw Failure.refused
            }
            switch (namespace, name) {
            case ("wasi_snapshot_preview1", "proc_exit"): break
            case ("wasi_snapshot_preview1", _):
                guard type.results == [.i32], wasi.contains(name) else { throw Failure.refused }
                if ["random_get", "environ_sizes_get", "args_sizes_get"].contains(name) {
                    guard type.parameters == [.i32, .i32] else { throw Failure.refused }
                }
            case ("swift_ffi", "dependency_get"):
                guard type.results == [.i64] else { throw Failure.refused }
            case ("swift_ffi", "foreign_release"), ("iso_hot", "log"):
                guard type.results.isEmpty else { throw Failure.refused }
            case ("iso_hot", "host_value"):
                guard type.results == [.i32] else { throw Failure.refused }
            case ("swift_ffi", "closure_invoke"), ("swift_ffi", "async_complete"),
                 ("swift_ffi", "task_enqueue"), ("swift_ffi", "task_enqueue_after"),
                 ("iso_hot", "epoch_millis"), ("iso_hot", "schedule_render"), ("iso_hot", "schedule_render_for"),
                 ("iso_hot", "platform_command"), ("iso_hot", "render_tree"), ("iso_hot", "render_tree_for"): break
            default: throw Failure.refused
            }
            imports.define(module: namespace, name: name, Function(store: store, type: type) { caller, args in
                try stub(namespace, name, caller: caller, args: args)
            })
        }
        try Task.checkCancellation()
        guard .now < deadline else { throw Failure.timedOut }
        let instance = try module.instantiate(store: store, imports: imports)
        guard let memory = instance.exports[memory: "memory"],
              let start = instance.exports[function: "_initialize"],
              start.type.parameters.isEmpty, start.type.results.isEmpty,
              let alloc = instance.exports[function: "shaker_tool_alloc"],
              alloc.type.parameters == [.i32], alloc.type.results == [.i32],
              let process = instance.exports[function: "shaker_tool_call"],
              process.type.parameters == [.i32, .i32, .i32], process.type.results == [.i32]
        else { throw Failure.refused }
        try Task.checkCancellation()
        _ = try start.invoke([])
        let capacity = UInt32(ToolMessage.limit)
        guard let pointer = try alloc.invoke([.i32(capacity)]).first?.i32, pointer != 0 else {
            throw Failure.refused
        }
        try memory.withUnsafeMutableBufferPointer(offset: UInt(pointer), count: ToolMessage.limit) {
            $0.copyBytes(from: input)
        }
        let output = try process.invoke([.i32(pointer), .i32(UInt32(input.count)), .i32(capacity)])
        guard let size = output.first?.i32, size > 0, size <= capacity else { throw Failure.refused }
        return try memory.withUnsafeBufferPointer(offset: UInt(pointer), count: Int(size)) { Data($0) }
    }

    /// Mirror the worker's structural limits before instantiating any guest.
    /// WasmKit still parses and validates the complete binary independently.
    private static func checkSections(_ bytes: [UInt8]) throws {
        var offset = 8
        var end = bytes.count
        var sections = Set<UInt8>()
        var count = 0
        func byte() throws -> UInt8 {
            guard offset < end else { throw Failure.refused }
            defer { offset += 1 }
            return bytes[offset]
        }
        func word() throws -> Int {
            var value: UInt32 = 0
            for shift in stride(from: 0, through: 28, by: 7) {
                let part = try byte()
                guard shift < 28 || part < 16 else { throw Failure.refused }
                value |= UInt32(part & 127) << shift
                if part < 128, let size = Int(exactly: value) { return size }
            }
            throw Failure.refused
        }
        func limits(maximum: Int) throws {
            guard try word() == 1 else { throw Failure.refused }
            let initial = try word(), limit = try word()
            guard initial <= limit, limit <= maximum, offset == end else { throw Failure.refused }
        }
        while offset < bytes.count {
            count += 1
            end = bytes.count
            let id = try byte(), size = try word()
            guard count <= 4_096, size <= bytes.count - offset, id <= 12, id != 8,
                  id == 0 || sections.insert(id).inserted else { throw Failure.refused }
            end = offset + size
            if id != 0 {
                let items = try word()
                switch id {
                case 1:
                    guard items <= 4_096 else { throw Failure.refused }
                    for _ in 0..<items {
                        guard try byte() == 0x60 else { throw Failure.refused }
                        for _ in 0..<2 {
                            let values = try word()
                            guard values <= 256 else { throw Failure.refused }
                            for _ in 0..<values {
                                guard try (0x7c...0x7f).contains(byte()) else { throw Failure.refused }
                            }
                        }
                    }
                    guard offset == end else { throw Failure.refused }
                case 2: guard items <= 64 else { throw Failure.refused }
                case 3, 10: guard items <= 200_000 else { throw Failure.refused }
                case 4:
                    guard items == 1, try byte() == 0x70 else { throw Failure.refused }
                    try limits(maximum: 200_000)
                case 5:
                    guard items == 1 else { throw Failure.refused }
                    try limits(maximum: 2_048)
                case 7: guard items <= 128 else { throw Failure.refused }
                default: guard items <= 32_768 else { throw Failure.refused }
                }
            }
            offset = end
        }
        guard sections.contains(5) else { throw Failure.refused }
    }

    private static let wasi: Set<String> = [
        "args_sizes_get", "environ_sizes_get", "args_get", "environ_get", "fd_prestat_get", "random_get",
        "clock_res_get", "clock_time_get", "fd_close", "fd_fdstat_get", "fd_fdstat_set_flags", "fd_filestat_get",
        "fd_filestat_set_size", "fd_filestat_set_times", "fd_pread", "fd_prestat_dir_name", "fd_read",
        "fd_readdir", "fd_seek", "fd_sync", "fd_write", "path_create_directory", "path_filestat_get",
        "path_filestat_set_times", "path_link", "path_open", "path_readlink", "path_remove_directory",
        "path_rename", "path_symlink", "path_unlink_file", "poll_oneoff",
    ]

    /// Empty process metadata, short random fills for the Swift runtime
    /// and no service bindings. Unknown WASI calls return ENOSYS.
    private static func stub(_ namespace: String, _ name: String, caller: borrowing Caller,
                             args: [Value]) throws -> [Value] {
        switch (namespace, name) {
        case ("swift_ffi", "dependency_get"): return [.i64(0)]
        case ("swift_ffi", "foreign_release"), ("iso_hot", "log"): return []
        case ("iso_hot", "host_value"): return [.i32(.max)]
        case ("wasi_snapshot_preview1", "random_get"):
            guard args.count == 2, args[1].i32 <= 4_096,
                  case .memory(let memory) = caller.instance?.export("memory") else { throw Failure.refused }
            try memory.withUnsafeMutableBufferPointer(offset: UInt(args[0].i32), count: Int(args[1].i32)) { bytes in
                for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
            }
            return [.i32(0)]
        case ("wasi_snapshot_preview1", "environ_sizes_get"), ("wasi_snapshot_preview1", "args_sizes_get"):
            guard case .memory(let memory) = caller.instance?.export("memory") else { throw Failure.refused }
            for arg in args {
                try memory.withUnsafeMutableBufferPointer(offset: UInt(arg.i32), count: 4) {
                    $0.storeBytes(of: UInt32(0), as: UInt32.self)
                }
            }
            return [.i32(0)]
        case ("wasi_snapshot_preview1", "environ_get"), ("wasi_snapshot_preview1", "args_get"): return [.i32(0)]
        case ("wasi_snapshot_preview1", "fd_prestat_get"): return [.i32(8)]
        case ("wasi_snapshot_preview1", "proc_exit"): throw Failure.refused
        case ("wasi_snapshot_preview1", _): return [.i32(52)]
        default: throw Failure.refused
        }
    }
}
#endif
