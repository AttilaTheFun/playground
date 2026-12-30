import Foundation

/// Files instead of pipes. A compiler or view service may keep an inherited
/// descriptor alive long after the request ends. Never print an app's logs.
final class Child {
    let process = Process()
    private let output: URL
    private let errors: URL
    private let folder: URL

    init(_ executable: URL, _ arguments: [String], in work: URL,
         environment: [String: String]? = nil, input: Data = Data()) throws {
        folder = work.appendingPathComponent(UUID().uuidString)
        output = folder.appendingPathComponent("out")
        errors = folder.appendingPathComponent("err")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let stdin = folder.appendingPathComponent("in")
        try input.write(to: stdin)
        try Data().write(to: output)
        try Data().write(to: errors)
        let reader = try FileHandle(forReadingFrom: stdin)
        let stdout = try FileHandle(forWritingTo: output)
        let stderr = try FileHandle(forWritingTo: errors)
        defer { try? reader.close(); try? stdout.close(); try? stderr.close() }
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = work
        process.environment = environment
        process.standardInput = reader
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
    }

    func log() throws -> String {
        try String(decoding: Data(contentsOf: errors) + Data(contentsOf: output), as: UTF8.self)
    }

    func stop() throws {
        guard process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(10)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        guard !process.isRunning else { throw Failure("The test process did not end") }
    }

    func wait(seconds: TimeInterval = 120) throws -> Result {
        let deadline = Date().addingTimeInterval(seconds)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        guard !process.isRunning else {
            try stop()
            throw Failure("Timeout running \(process.executableURL?.lastPathComponent ?? "child")")
        }
        guard process.terminationReason == .exit else { throw Failure("Child ended by signal \(process.terminationStatus)") }
        return try Result(status: process.terminationStatus,
                          output: String(decoding: Data(contentsOf: output), as: UTF8.self),
                          errors: String(decoding: Data(contentsOf: errors), as: UTF8.self))
    }
}
