// Verify the signed products themselves. The signing host and Bazel running
// inside the macOS guest need not see the same environment.
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("check_apple_repository: \(message)\n".utf8))
    exit(1)
}

guard CommandLine.arguments.count == 4 else {
    fail("expected owner/repository, iOS .ipa and macOS .zip")
}
let repository = CommandLine.arguments[1]
guard repository.split(separator: "/", omittingEmptySubsequences: false).count == 2,
      !repository.hasPrefix("/"), !repository.hasSuffix("/") else {
    fail("expected owner/repository")
}

func check(_ archive: String, entry: String) {
    let unzip = Process()
    unzip.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    unzip.arguments = ["unzip", "-p", URL(fileURLWithPath: archive).path, entry]
    let pipe = Pipe()
    unzip.standardOutput = pipe
    do {
        try unzip.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else {
            fail("cannot read \(entry) in \(archive)")
        }
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        guard let info = plist as? [String: Any],
              let value = info["ShireworksRepository"] as? String, value == repository else {
            fail("\(entry) must set ShireworksRepository to \(repository)")
        }
        print("\(entry) reports to \(repository)")
    } catch {
        fail("\(entry) in \(archive) could not be checked (\(error))")
    }
}

check(CommandLine.arguments[2], entry: "Payload/Playground.app/Info.plist")
check(CommandLine.arguments[3], entry: "Playground.app/Contents/Info.plist")
