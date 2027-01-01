#if os(Linux) && canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace
import SwiftUI

/// Isomer's Linux host owns one desktop window per process. The child opens
/// a fresh review. The command line can never grant execution permission.
struct LinuxProductApplication: App {
    static let option = "--review-product"

    static func open(_ package: URL, product: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        process.arguments = [option, package.path, product]
        try process.run()
    }

    var body: some Scene {
        WindowGroup("Shaker · Run") { LinuxProductWindow() }
    }
}

private struct LinuxProductWindow: View {
    @State private var runner: NativeProductRunner?
    @State private var problem: String?

    var body: some View {
        Group {
            if let runner { NativeProductPanel(runner: runner) }
            else if let problem { Text(problem).padding() }
            else { ProgressView("Opening product…") }
        }
        .task {
            guard runner == nil else { return }
            do {
                let args = CommandLine.arguments
                guard args.count == 4, args[2].hasPrefix("/") else { throw NativeProductPlan.Issue.unsupported }
                let url = URL(fileURLWithPath: args[2], isDirectory: true)
                guard let folder = try SwiftPackageFolder(opening: url, includingResources: true)
                else { throw NativeProductPlan.Issue.unsupported }
                let review = try NativeProductRunner(package: folder, product: args[3])
                #if canImport(ShakerMCP)
                review.pendingReview = { LiveEditorAgent.savedReview }
                #endif
                runner = review
            } catch { problem = error.localizedDescription }
        }
    }
}
#endif
