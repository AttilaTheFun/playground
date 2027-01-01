import Foundation
#if canImport(ArgumentParser)
import ArgumentParser
#endif

enum AppleReviewCommand: String, CaseIterable {
    case compact, pictures, gallery, stage, verify, upgrade

    func run(_ args: [String]) throws {
        func url(_ index: Int) -> URL { URL(fileURLWithPath: args[index]) }
        func emit(_ result: some Encodable) throws {
            try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(result))
        }
        switch self {
        case .compact:
            let work = try ReviewFiles.temporary("compact")
            defer { try? ReviewFiles.manager.removeItem(at: work) }
            let fixture = URL(fileURLWithPath: "tests/e2e/compact", isDirectory: true)
            try CompactReview(tools: ReviewTools(work: work), fixture: fixture).run(args)
        case .pictures where args.count == 2:
            try emit(CompactPictures.collect(results: url(0), destination: url(1)))
        case .gallery where args.count == 1:
            try emit(MacGallery.ready(capture: url(0)))
        case .stage where args.count == 4:
            try emit(MacPackages.stage(shipped: url(0), checkout: url(1), document: url(2), module: args[3]))
        case .verify where args.count == 1:
            let original = try JSONDecoder().decode([String: Data].self, from: FileHandle.standardInput.readDataToEndOfFile())
            try MacPackages.verify(document: url(0), original: original)
        case .upgrade where args.count == 2:
            try MacUpgrade.check(before: url(0), after: url(1))
        default:
            throw ReviewFailure("Expected compact IPA RESULTS, pictures RESULTS DEST, gallery PNG, stage ZIP SOURCES DOC MODULE, verify DOC or upgrade OLD_ZIP NEW_ZIP")
        }
    }
}

#if canImport(ArgumentParser)
extension AppleReviewCommand: ExpressibleByArgument {}

@main struct AppleReviewMain: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "apple-review",
        abstract: "Run disposable Apple package reviews. See tools/proof/AppleReview.md for command arguments.")
    @Argument var command: AppleReviewCommand
    @Argument(parsing: .captureForPassthrough) var arguments: [String] = []
    mutating func run() throws { try command.run(arguments) }
}
#else
// In a clean Xcode image the same commands build without SwiftPM resolution.
@main struct AppleReviewMain {
    static func main() {
        do {
            var words = CommandLine.arguments.dropFirst()
            guard let verb = words.popFirst(), let command = AppleReviewCommand(rawValue: verb) else {
                throw ReviewFailure("Expected compact, pictures, gallery, stage, verify or upgrade")
            }
            try command.run(Array(words))
        } catch {
            FileHandle.standardError.write(Data("Apple review failed. \(error)\n".utf8))
            exit(1)
        }
    }
}
#endif
