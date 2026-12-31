import Foundation
import ShakerMCP
import ShakerPreviewWorker

/// Re-enter the production worker exactly as Shaker's desktop entry does.
@main enum Host {
    static func main() throws {
        guard CommandLine.arguments.dropFirst().elementsEqual([LiveFunction.argument]) else { return }
        if CommandLine.arguments[0].hasSuffix("/stall") {
            _ = readLine()
            Thread.sleep(forTimeInterval: 3)
            return
        }
        try runShakerLiveFunctionWorker()
    }
}
