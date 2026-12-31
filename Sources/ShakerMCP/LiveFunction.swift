#if os(macOS) || os(Linux)
import Foundation
#if os(macOS)
import Darwin
#else
import Glibc
#endif

/// A separate child for each installed function. No user-supplied module,
/// file path, framework or process environment crosses the worker boundary.
public final class LiveFunction: Sendable {
    public enum Request: Codable {
        case compile(name: String, source: String)
        case call(SIMD4<Float>)
    }
    public enum Reply: Codable {
        case ready(compileMS: Double)
        case value(Float)
        case failure(String)
    }
    public static let argument = "live-function-worker"
    private let input: FileHandle
    private let output: FileHandle
    private let worker: PreviewProcess
    private let lock = NSLock()

    public init(executable: URL) throws {
        let stdin = Pipe(), stdout = Pipe()
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        #if os(macOS)
        guard fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw POSIXError(.EIO) }
        #endif
        worker = try PreviewProcess(executable, [Self.argument], input: stdin, output: stdout)
    }

    deinit {
        // Reaping a stopped compiler can take 100 ms. Never do it on the
        // display thread, even when replacing a trapped function.
        DispatchQueue.global().async { [worker] in worker.stop() }
    }

    /// Only a spare worker may compile, never the one answering the game.
    public func compile(name: String, source: String) throws -> Double {
        guard source.utf8.count <= 65_536, !source.utf8.contains(0) else {
            throw ToolError("Use Swift source of at most 64 KiB without null characters.")
        }
        return try lock.withLock {
            let deadline = DispatchWorkItem { [worker] in worker.stop() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: deadline)
            defer { deadline.cancel() }
            guard case .ready(let ms) = try exchange(.compile(name: name, source: source), before: .now() + 5),
                  ms.isFinite, ms >= 0
            else { throw ToolError("Unexpected live compiler reply.") }
            return ms
        }
    }

    /// The live thread spends at most a small part of a frame waiting for
    /// input. The request fits in a pipe atomically, with one call in flight.
    public func call(_ arguments: SIMD4<Float>, within bounds: ClosedRange<Float>,
                     before deadline: DispatchTime = .now() + .milliseconds(6)) throws -> Float {
        guard lock.try() else { throw ToolError("The live function is busy.") }
        defer { lock.unlock() }
        guard case .value(let result) = try exchange(.call(arguments), before: deadline),
              result.isFinite, bounds.contains(result) else {
            throw ToolError("Expected a finite result between \(bounds.lowerBound) and \(bounds.upperBound).")
        }
        return result
    }

    private func write(_ data: Data) throws {
        #if os(Linux)
        // A worker can close stdin after the liveness check. Block SIGPIPE
        // only on this thread during the synchronous write. A previously
        // blocked signal or pending delivery belongs to the caller.
        var pipe = sigset_t()
        var old = sigset_t()
        sigemptyset(&pipe)
        sigaddset(&pipe, SIGPIPE)
        guard pthread_sigmask(SIG_BLOCK, &pipe, &old) == 0 else { throw POSIXError(.EIO) }
        defer { pthread_sigmask(SIG_SETMASK, &old, nil) }
        var pending = sigset_t()
        guard sigpending(&pending) == 0 else { throw POSIXError(.EIO) }
        let wasPending = sigismember(&pending, SIGPIPE) == 1
        do {
            try input.write(contentsOf: data)
        } catch {
            if !wasPending {
                var now = timespec()
                while sigtimedwait(&pipe, nil, &now) == -1 && errno == EINTR {}
            }
            throw error
        }
        #else
        try input.write(contentsOf: data)
        #endif
    }

    private func exchange(_ request: Request, before deadline: DispatchTime) throws -> Reply {
        guard DispatchTime.now() < deadline else { throw ToolError("The live function timed out.") }
        guard worker.isRunning else { throw ToolError("The live compiler stopped.") }
        var received = false
        defer {
            // A late reply must never satisfy the next request on this pipe.
            if !received {
                try? input.close()
                DispatchQueue.global().async { [worker] in worker.stop() }
            }
        }
        try write(JSONEncoder().encode(request) + [10])
        var line = Data()
        repeat {
            let now = DispatchTime.now()
            guard now < deadline else { throw ToolError("The live function timed out.") }
            let remaining = (deadline.uptimeNanoseconds - now.uptimeNanoseconds + 999_999) / 1_000_000
            var event = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&event, 1, Int32(clamping: remaining)) > 0 else {
                throw ToolError("The live function timed out.")
            }
            let chunk = output.availableData
            guard !chunk.isEmpty, line.count + chunk.count <= 16_384 else {
                throw ToolError("The live compiler stopped or sent an invalid reply.")
            }
            line.append(chunk)
        } while line.last != 10
        let response = try JSONDecoder().decode(Reply.self, from: line)
        received = true
        if case .failure(let message) = response { throw ToolError(message) }
        return response
    }
}
#endif
