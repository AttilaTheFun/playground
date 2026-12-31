import Foundation
import ShakerMCP
import ShakerPreviewWorker
#if os(Linux)
import Glibc
#endif

/// Re-enter the production worker exactly as Shaker's desktop entry does.
@main enum Host {
    static func main() throws {
        #if os(Linux)
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "check-closed" {
            // Use default signal handling in this isolated process so the
            // test harness cannot hide an unhandled broken pipe.
            signal(SIGPIPE, SIG_DFL)
            var set = sigset_t()
            sigemptyset(&set)
            sigaddset(&set, SIGPIPE)
            pthread_sigmask(SIG_UNBLOCK, &set, nil)
            let link = URL(fileURLWithPath: CommandLine.arguments[2])
            let live = try LiveFunction(executable: link)
            for _ in 0..<400 {
                if FileManager.default.fileExists(atPath: link.path + ".ready") { break }
                usleep(5_000)
            }
            guard FileManager.default.fileExists(atPath: link.path + ".ready") else { exit(2) }
            do {
                _ = try live.compile(name: "gravityV1", source: "// broken pipe")
                exit(3)
            } catch {
                var restored = sigset_t()
                pthread_sigmask(SIG_SETMASK, nil, &restored)
                guard sigismember(&restored, SIGPIPE) == 0 else { exit(4) }
                return
            }
        }
        if CommandLine.arguments[0].hasSuffix("/closed") {
            // No read. The child is still running as its parent writes.
            close(STDIN_FILENO)
            try Data().write(to: URL(fileURLWithPath: CommandLine.arguments[0] + ".ready"))
            usleep(3_000_000)
            return
        }
        #endif
        guard CommandLine.arguments.dropFirst().elementsEqual([LiveFunction.argument]) else { return }
        if CommandLine.arguments[0].hasSuffix("/stall") {
            _ = readLine()
            Thread.sleep(forTimeInterval: 3)
            return
        }
        try runShakerLiveFunctionWorker()
    }
}
