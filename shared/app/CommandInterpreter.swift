#if canImport(WasmKit) && canImport(WasmKitWASI)
import Foundation
@_spi(Fuzzing) import WasmKit
import WasmKitWASI

/// A one-shot command from the embedded compiler. The guest and all its
/// resources belong to one dedicated thread, including while readLine waits.
final class CommandInterpreter: Sendable {
    enum Event: Sendable, Equatable {
        case stdout(String), stderr(String), waiting
        case exited(Int32), stopped, failed(String)
    }

    let events: AsyncStream<Event>
    private let console: Console
    private let wasm: Data
    private let title: String
    private let resources: [[String: Data]]

    init(wasm: Data, title: String, resources: [[String: Data]] = []) {
        let (events, output) = AsyncStream.makeStream(of: Event.self)
        let console = Console(output)
        output.onTermination = { [weak console] _ in console?.stop() }
        self.events = events
        self.console = console
        self.wasm = wasm
        self.title = title
        self.resources = resources
    }

    func start() {
        guard console.begin() else { return }
        Thread.detachNewThread { [console, wasm, title, resources] in
            let guest = CommandGuest(console)
            do {
                let result = try guest.run(wasm, title: title, resources: resources)
                guest.finish(.exited(Int32(bitPattern: result)))
            } catch let failure as CommandFault {
                guest.finish(.failed(failure.rawValue))
            } catch {
                guest.finish(.failed("The command stopped unexpectedly or exceeded its execution limit."))
            }
        }
    }

    /// One response per waiting event. A false result leaves the line unsent.
    @discardableResult func send(_ line: String) -> Bool { console.send(line) }
    func eof() { console.eof() }
    func stop() { console.stop() }
    deinit { console.stop() }
}

private enum CommandFault: String, Error {
    case unsupported = "This command needs a different runtime."
    case resources = "The command resources are too large or have an invalid path."
    case output = "Stopped at the terminal output limit."
    case limit = "The command exceeded its execution limit."
}

/// The condition guards every mutable field. Only the interpreter thread
/// waits. The UI can wake an input wait or interrupt a running engine.
private final class Console: @unchecked Sendable {
    typealias Event = CommandInterpreter.Event
    let output: AsyncStream<Event>.Continuation
    private let condition = NSCondition()
    private var started = false
    private var stopped = false
    private var waiting = false
    private var ended = false
    private var pending = [UInt8]()
    private var ticker: EpochTicker?
    private var seconds = 0

    init(_ output: AsyncStream<Event>.Continuation) { self.output = output }

    func begin() -> Bool {
        condition.withLock {
            guard !started, !stopped else { return false }
            started = true
            return true
        }
    }

    func monitor(_ ticker: EpochTicker) throws -> DispatchSourceTimer {
        try condition.withLock {
            guard !stopped else { throw CancellationError() }
            self.ticker = ticker
        }
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        return timer
    }

    private func tick() {
        condition.withLock {
            guard !waiting else { return }
            seconds += 1
            if seconds >= 15 { ticker?.increment() }
        }
    }

    func stop() {
        let beforeStart = condition.withLock {
            guard !stopped else { return false }
            stopped = true
            condition.signal()
            ticker?.increment()
            return !started
        }
        if beforeStart { finish(.stopped) }
    }

    func finish(_ result: Event) {
        let final = condition.withLock {
            ticker = nil
            return stopped ? Event.stopped : result
        }
        output.yield(final)
        output.finish()
    }

    func eof() {
        condition.withLock {
            ended = true
            condition.signal()
        }
    }

    func send(_ line: String) -> Bool {
        guard line.utf8.count <= 65_536 else { return false }
        return condition.withLock {
            guard waiting, pending.isEmpty, !stopped, !ended else { return false }
            pending = Array(line.utf8)
            pending.append(10)
            condition.signal()
            return true
        }
    }

    func readLine() throws -> [UInt8] {
        condition.lock()
        defer { condition.unlock() }
        if !ended && !stopped {
            waiting = true
            condition.unlock()
            output.yield(.waiting)
            condition.lock()
            while pending.isEmpty && !ended && !stopped { condition.wait() }
            waiting = false
        }
        guard !stopped else { throw CancellationError() }
        defer { pending = [] }
        return pending
    }
}

private final class CommandLimits: ResourceLimiter {
    func limitMemoryGrowth(to desired: Int) throws -> Bool { desired <= 128 * 1024 * 1024 }
    func limitTableGrowth(to desired: Int) throws -> Bool { desired <= 200_000 }
}

private final class CommandGuest {
    private let console: Console
    private var input = ArraySlice<UInt8>()
    private var output = [Data(), Data()]
    private var writes = 16_384
    private var bytes = 1_048_576
    private var opens = 4096
    private var calls = 250_000

    init(_ console: Console) { self.console = console }

    func run(_ wasm: Data, title: String, resources: [[String: Data]]) throws -> UInt32 {
        guard wasm.count <= 64 * 1024 * 1024, title.utf8.count <= 1024 else { throw CommandFault.limit }
        let engine = Engine(configuration: EngineConfiguration(fuelMetering: true, epochInterruption: true))
        let store = Store(engine: engine)
        store.resourceLimiter = CommandLimits()
        store.fuel = Fuel(remaining: 250_000_000)
        store.setEpochDeadline(ticksBeyondCurrent: 1)
        let timer = try console.monitor(engine.epochTicker)
        defer { timer.cancel() }
        let module = try parseWasm(bytes: Array(wasm))
        let wasi = try Self.bridge(title, resources: resources)
        defer { try? wasi.close() }
        // The bridge installs no process descriptors, paths or environment.
        // Only functions with a matching preview1 signature can be called.
        let capabilities: [WasmKitWASI.WASICapability] = [.environment, .clocks, .random, .stdio, .fileSystem, .process]
        let functions = wasi.hostFunctions(capabilities: capabilities)
        var imports = Imports()
        for item in module.imports {
            guard item.module == "wasi_snapshot_preview1", case .function(let index) = item.descriptor,
                  let host = functions[item.name], host.type == module.functionType(at: index)
            else { throw CommandFault.unsupported }
            let name = item.name
            imports.define(module: item.module, name: name, Function(store: store, type: host.type) { [self] caller, args in
                guard case .memory(let memory) = caller.instance?.export("memory") else { throw CommandFault.unsupported }
                return try call(name, args, memory) ?? host.implementation(memory, args)
            })
        }
        do {
            let instance = try module.instantiate(store: store, imports: imports)
            let api = instance.exports
            guard let memory = api[memory: "memory"], let initialize = api[function: "_initialize"],
                  let setbuf = api[function: "setbuf"], let flush = api[function: "fflush"],
                  let main = api[function: "__main_void"], main.type.results == [.i32]
            else { throw CommandFault.unsupported }
            _ = try initialize.invoke()
            // libc exports the addresses of its FILE* globals. Show the
            // prompt immediately, even if it doesn't end with a newline.
            for symbol in ["stdout", "stderr"] {
                guard case .i32(let address) = api[global: symbol]?.value else { throw CommandFault.unsupported }
                let pointer = try memory.withUnsafeBufferPointer(offset: UInt(address), count: 4) {
                    $0.loadUnaligned(as: UInt32.self)
                }
                _ = try setbuf.invoke([.i32(pointer), .i32(0)])
            }
            let code = try main.invoke()[0].i32
            _ = try flush.invoke([.i32(0)])
            return code
        } catch let exit as CommandExit {
            return exit.code
        }
    }

    private static func bridge(_ title: String, resources: [[String: Data]]) throws -> WASIBridgeToHost {
        guard resources.count <= 8 else { throw CommandFault.resources }
        let files = try MemoryFileSystem()
        var count = 128, budget = 16 * 1024 * 1024
        for (index, bundle) in resources.enumerated() {
            for (path, data) in bundle {
                guard count > 0, data.count <= budget, !path.isEmpty, path.utf8.count <= 1024,
                      !path.contains("\\"), !path.utf8.contains(0),
                      path.split(separator: "/", omittingEmptySubsequences: false)
                        .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw CommandFault.resources }
                count -= 1
                budget -= data.count
                try files.addFile(at: "/tmp/shaker-bundle-\(index)/" + path, content: data)
            }
        }
        let options = WASIBridgeToHost.FileSystemOptions.memory(files)
        return try WASIBridgeToHost(args: [title], fileSystem: count == 128 ? options :
            options.withPreopens([.init(guestPath: "/tmp", hostPath: "/tmp")]))
    }

    private struct CommandExit: Error { let code: UInt32 }

    /// Nil delegates a bounded read-only operation to WasmKit's memory filesystem.
    private func call(_ name: String, _ args: [Value], _ memory: Memory) throws -> [Value]? {
        calls -= 1
        guard calls >= 0 else { throw CommandFault.limit }
        switch name {
        case "proc_exit": throw CommandExit(code: args[0].i32)
        case "fd_read", "fd_write":
            let fd = args[0].i32
            guard args[2].i32 <= 1024 else { throw CommandFault.limit }
            if name == "fd_read", fd > 2 { return nil }
            guard name == "fd_read" ? fd == 0 : fd == 1 || fd == 2 else { return [.i32(8)] }
            try transfer(Int(fd), args, memory)
            return [.i32(0)]
        case "path_open":
            guard args[4].i32 & ~2 == 0 else { return [.i32(69)] } // EROFS
            opens -= 1
            guard opens >= 0 else { throw CommandFault.limit }
            fallthrough
        case "path_filestat_get":
            guard args[3].i32 <= 4096 else { throw CommandFault.limit }
        case "fd_pread":
            guard args[2].i32 <= 1024 else { throw CommandFault.limit }
        case "random_get":
            guard args[1].i32 <= 65_536 else { throw CommandFault.limit }
        case "args_get", "args_sizes_get", "environ_get", "environ_sizes_get", "clock_res_get", "clock_time_get",
             "fd_prestat_get", "fd_prestat_dir_name", "fd_fdstat_get", "fd_filestat_get", "fd_close",
             "fd_readdir", "fd_seek", "fd_tell": break
        default: return [.i32(52)] // ENOSYS, including any other mutation, poll and sockets
        }
        return nil
    }

    private func transfer(_ fd: Int, _ args: [Value], _ memory: Memory) throws {
        let size = Int(args[2].i32) * 8
        var transferred = 0
        if fd != 0 {
            writes -= 1
            guard writes >= 0 else { throw CommandFault.output }
        }
        for offset in stride(from: 0, to: size, by: 8) {
            let (address, count) = try memory.withUnsafeBufferPointer(offset: UInt(args[1].i32) + UInt(offset), count: 8) {
                (UInt($0.loadUnaligned(as: UInt32.self)), Int($0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)))
            }
            if count == 0 { continue }
            if fd == 0 {
                if input.isEmpty { input = try console.readLine()[...] }
                let part = input.prefix(count)
                try memory.withUnsafeMutableBufferPointer(offset: address, count: part.count) { $0.copyBytes(from: part) }
                transferred += part.count
                input = input.dropFirst(part.count)
                if input.isEmpty { break }
            } else {
                guard count <= bytes else { throw CommandFault.output }
                bytes -= count
                try memory.withUnsafeBufferPointer(offset: address, count: count) { output[fd - 1].append(contentsOf: $0) }
                transferred += count
            }
        }
        if fd != 0 { emit(fd - 1) }
        try memory.withUnsafeMutableBufferPointer(offset: UInt(args[3].i32), count: 4) {
            $0.storeBytes(of: UInt32(transferred), as: UInt32.self)
        }
    }

    // A UTF-8 scalar may cross two libc writes. Keep its trailing prefix
    // separately for each stream, without holding back ordinary prompts.
    private func emit(_ stream: Int, final: Bool = false) {
        let data = output[stream]
        var count = data.count
        if !final {
            for (distance, byte) in data.suffix(3).reversed().enumerated() where byte & 0xc0 != 0x80 {
                let length = byte < 0xc2 ? 1 : byte < 0xe0 ? 2 : byte < 0xf0 ? 3 : 4
                if distance + 1 < length { count -= distance + 1 }
                break
            }
        }
        guard count > 0 else { return }
        let text = String(decoding: data.prefix(count), as: UTF8.self)
        output[stream] = Data(data.dropFirst(count))
        console.output.yield(stream == 0 ? .stdout(text) : .stderr(text))
    }

    func finish(_ event: CommandInterpreter.Event) {
        emit(0, final: true)
        emit(1, final: true)
        console.finish(event)
    }
}
#endif
