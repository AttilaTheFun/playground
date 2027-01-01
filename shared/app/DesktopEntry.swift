#if canImport(ShakerPreviewWorker) && (os(macOS) || os(Linux))
import ShakerMCP
import ShakerPreviewWorker
import SwiftUI

/// Check the exact worker invocation before creating any app, UI, user
/// preferences or authentication services.
@main
enum ShakerEntry {
    @MainActor static func main() throws {
        if CommandLine.arguments.dropFirst().elementsEqual(["--mcp"]) {
            DesktopBridge.serveStandardIO()
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["game-worker"]) {
            try runShakerPreviewWorker()
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual([LiveFunction.argument]) {
            try runShakerLiveFunctionWorker()
            return
        }
        #if os(macOS)
        ShakerApp.main()
        #else
        if CommandLine.arguments.dropFirst().first == LinuxProductApplication.option {
            LinuxProductApplication.main()
        } else {
            ShakerDesktopApp.main()
        }
        #endif
    }
}
#endif
