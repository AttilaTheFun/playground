import Foundation

#if os(Linux)
  import Glibc
#elseif os(macOS)
  import Darwin
#endif

/// Foundation.Process reaps asynchronously. Checking isRunning before kill()
/// would leave a window for PID reuse. On POSIX the worker has one owner:
/// every signal and waitpid runs under this lock, and reaping is final.
final class PreviewProcess: @unchecked Sendable {
  #if os(Linux) || os(macOS)
    private let lock = NSLock()
    private let pid: pid_t
    private var status: Int32?

    init(_ executable: URL, _ arguments: [String], input: Pipe, output: Pipe) throws {
      func check(_ result: Int32) throws {
        if result != 0 { throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO) }
      }
      #if os(macOS)
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
      #else
        var actions = posix_spawn_file_actions_t()
        var attributes = posix_spawnattr_t()
      #endif
      try check(posix_spawn_file_actions_init(&actions))
      defer { posix_spawn_file_actions_destroy(&actions) }
      try check(posix_spawnattr_init(&attributes))
      defer { posix_spawnattr_destroy(&attributes) }
      try check(
        posix_spawn_file_actions_adddup2(&actions, input.fileHandleForReading.fileDescriptor, 0))
      try check(
        posix_spawn_file_actions_adddup2(&actions, output.fileHandleForWriting.fileDescriptor, 1))
      try check(posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0))
      // A dispatch thread can block signals, and the CLI ignores broken
      // pipes. Neither policy should prevent the worker from stopping.
      var mask = sigset_t()
      var defaults = sigset_t()
      sigemptyset(&mask)
      sigemptyset(&defaults)
      for signal in [SIGPIPE, SIGTERM, SIGINT] { sigaddset(&defaults, signal) }
      try check(posix_spawnattr_setsigmask(&attributes, &mask))
      try check(posix_spawnattr_setsigdefault(&attributes, &defaults))
      var flags = Int16(POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)
      #if os(macOS)
        flags |= Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)
      #else
        try check(posix_spawn_file_actions_addclosefrom_np(&actions, 3))
      #endif
      try check(posix_spawnattr_setflags(&attributes, flags))
      let argv = ([executable.path] + arguments).map { strdup($0) }
      defer { argv.forEach { free($0) } }
      guard !argv.contains(nil) else { throw POSIXError(.ENOMEM) }
      var child: pid_t = 0
      try check(posix_spawn(&child, executable.path, &actions, &attributes, argv + [nil], [nil]))
      guard child > 0 else { throw POSIXError(.ECHILD) }
      pid = child
      try? input.fileHandleForReading.close()
      try? output.fileHandleForWriting.close()
    }

    // Only the owner reaps this specific child, never any other worker.
    private func runningLocked(block: Bool = false) -> Bool {
      guard status == nil else { return false }
      var result: Int32 = 0
      var waited: pid_t
      repeat {
        waited = waitpid(pid, &result, block ? 0 : WNOHANG)
      } while waited == -1 && errno == EINTR
      if waited == 0 { return true }
      status = waited == pid ? result : -1
      return false
    }

    var isRunning: Bool { lock.withLock { runningLocked() } }

    func stop() {
      lock.withLock {
        guard runningLocked() else { return }
        _ = kill(pid, SIGTERM)
        let grace = DispatchTime.now() + .milliseconds(100)
        while DispatchTime.now() < grace {
          if !runningLocked() { return }
          usleep(2_000)
        }
        if runningLocked() {
          _ = kill(pid, SIGKILL)
          _ = runningLocked(block: true)
        }
      }
    }

    func succeeded() -> Bool {
      // Do not block the deadline while waiting for normal exit after EOF.
      while isRunning { usleep(1_000) }
      return lock.withLock { status == 0 }
    }
  #else
    private let process = Process()
    init(_ executable: URL, _ arguments: [String], input: Pipe, output: Pipe) throws {
      process.executableURL = executable
      process.arguments = arguments
      process.environment = [:]
      process.standardInput = input
      process.standardOutput = output
      process.standardError = FileHandle.nullDevice
      try process.run()
    }
    var isRunning: Bool { process.isRunning }
    func stop() {
      if process.isRunning { process.terminate() }
      process.waitUntilExit()
    }
    func succeeded() -> Bool {
      process.waitUntilExit()
      return process.terminationStatus == 0
    }
  #endif
  deinit { stop() }
}
