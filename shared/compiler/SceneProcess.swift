#if os(macOS) || os(Linux)
    import Foundation
    import Dispatch
    #if os(macOS)
        import Darwin
    #else
        import Glibc
    #endif

    /// A single deadline spans queueing, compilation and linking. Only the
    /// compiler queue launches and waits for processes. Cancellation may
    /// arrive on any thread, including before the first tool starts.
    final class SceneProcess: @unchecked Sendable {
        private let lock = NSLock()
        private let deadline: DispatchTime
        private var cancelled = false
        private var active: Process?

        init(timeout: DispatchTimeInterval = .seconds(120)) {
            deadline = .now() + timeout
        }

        // These tools only write disposable build products. Do not let
        // a stalled frontend keep the shared compiler queue blocked.
        private func stopActiveTool() {
            if let active, active.isRunning, active.processIdentifier > 0 {
                _ = kill(active.processIdentifier, SIGKILL)
                self.active = nil
            }
        }

        func cancel() {
            lock.withLock {
                cancelled = true
                stopActiveTool()
            }
        }

        private var stopReason: String? {
            if lock.withLock({ cancelled }) { return "Scene compilation cancelled" }
            return DispatchTime.now() >= deadline ? "Scene compilation timed out" : nil
        }

        func run(
            _ tool: String, _ arguments: [String], _ environment: [String: String],
            started: ((Int32) -> Void)? = nil
        ) -> (status: Int32, output: String) {
            if let reason = stopReason { return (-1, reason) }
            guard let home = environment["HOME"] else { return (-1, "Missing scene build directory") }
            let directory = URL(fileURLWithPath: home, isDirectory: true)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.currentDirectoryURL = directory
            process.arguments = arguments
            var env = environment
            env["TMPDIR"] = home
            env["PATH"] = "/usr/bin:/bin"
            process.environment = env
            process.standardInput = FileHandle.nullDevice
            // A private file avoids waiting on a pipe retained by a tool's
            // child. Limit the diagnostics read back into the app.
            let output = directory.appendingPathComponent(UUID().uuidString + ".log")
            guard FileManager.default.createFile(atPath: output.path, contents: nil),
                let log = try? FileHandle(forUpdating: output)
            else { return (-1, "Cannot capture scene diagnostics") }
            defer {
                try? log.close()
                try? FileManager.default.removeItem(at: output)
            }
            process.standardError = log
            process.standardOutput = log
            do {
                try process.run()
                lock.withLock { active = process }
                defer { lock.withLock { active = nil } }
                started?(process.processIdentifier)
                while process.isRunning {
                    if stopReason != nil {
                        lock.withLock { stopActiveTool() }
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.01)
                }
                process.waitUntilExit()
                if let reason = stopReason { return (-1, reason) }
                try log.seek(toOffset: 0)
                let bytes = try log.read(upToCount: 65536) ?? Data()
                return (process.terminationStatus, String(decoding: bytes, as: UTF8.self))
            } catch {
                return (-1, String(describing: error))
            }
        }
    }
#endif
