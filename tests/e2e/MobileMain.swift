import Foundation

@main enum MobileMain {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--help"] || arguments == ["-h"] {
            print(MobileChecks.usage)
            return
        }
        do {
            let environment = ProcessInfo.processInfo.environment
            if let root = environment["BUILD_WORKSPACE_DIRECTORY"],
               !FileManager.default.changeCurrentDirectoryPath(root) {
                throw ReviewFailure("Could not enter the checkout")
            }
            let checks = try MobileChecks(arguments, environment: environment)
            let work = try ReviewFiles.temporary("mobile")
            defer { try? FileManager.default.removeItem(at: work) }
            try checks.run(tools: ReviewTools(work: work))
            print("All requested mobile checks passed.")
        } catch {
            FileHandle.standardError.write(Data("Mobile checks failed. \(error)\n".utf8))
            exit(1)
        }
    }
}
