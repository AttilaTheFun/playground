import Foundation

struct ReviewFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

enum ReviewFiles {
    static var manager: FileManager { .default }
    static let bundle = "com.LoganShire.Shaker"

    static func directory(_ url: URL) throws {
        try manager.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    static func temporary(_ name: String) throws -> URL {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).resolvingSymlinksInPath()
            .appendingPathComponent("shaker-\(name)-\(UUID().uuidString)", isDirectory: true)
        try directory(root)
        return root
    }

    /// Require a regular file below this directory, without following links in
    /// either the file or its parent directories. All write targets are private.
    static func data(_ root: URL, _ relative: String, limit: Int = 64 << 20) throws -> Data {
        var path = root
        let parts = relative.components(separatedBy: "/")
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.contains("\0") }) else {
            throw ReviewFailure("Invalid relative path")
        }
        for part in parts {
            guard try type(path) == .typeDirectory else { throw ReviewFailure("Invalid directory for \(relative)") }
            path.appendPathComponent(part)
        }
        let attributes = try manager.attributesOfItem(atPath: path.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= limit else {
            throw ReviewFailure("Invalid review file \(relative)")
        }
        return try Data(contentsOf: path)
    }

    static func type(_ url: URL) throws -> FileAttributeType {
        guard let type = try manager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
        else { throw ReviewFailure("Unknown file type") }
        return type
    }

    static func info(_ root: URL) throws -> [String: Any] {
        let bytes = try data(root, "Info.plist")
        guard let plist = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any],
              plist["CFBundleIdentifier"] as? String == bundle else { throw ReviewFailure("Expected Shaker.app") }
        return plist
    }
}

/// Use files for tools that can write large logs or launch longer lived children.
struct ReviewTools {
    let work: URL

    @discardableResult
    func run(_ name: String, _ arguments: [String], seconds: Double = 60, log: URL? = nil,
             accepting: [Int32] = [0]) throws -> Data {
        let output = log ?? work.appendingPathComponent(UUID().uuidString)
        try Data().write(to: output, options: .withoutOverwriting)
        defer { if log == nil { try? ReviewFiles.manager.removeItem(at: output) } }
        let file = try FileHandle(forWritingTo: output)
        defer { try? file.close() }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/" + name)
        task.arguments = arguments
        task.environment = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("SIMCTL_CHILD_") && !$0.key.hasPrefix("ISO_SHAKER_")
        }
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = file
        if log != nil { task.standardError = file }
        try task.run()
        let limit = ProcessInfo.processInfo.systemUptime + seconds
        while task.isRunning {
            guard ProcessInfo.processInfo.systemUptime < limit else {
                task.terminate()
                let until = ProcessInfo.processInfo.systemUptime + 5
                while task.isRunning, ProcessInfo.processInfo.systemUptime < until {
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if task.isRunning { kill(task.processIdentifier, SIGKILL) }
                task.waitUntilExit()
                throw ReviewFailure("\(name) timed out after \(Int(seconds)) seconds")
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard task.terminationReason == .exit && accepting.contains(task.terminationStatus) else {
            throw ReviewFailure("\(name) failed with status \(task.terminationStatus)")
        }
        return try Data(contentsOf: output)
    }

    func text(_ name: String, _ arguments: [String], accepting: [Int32] = [0]) throws -> String {
        try String(decoding: run(name, arguments, accepting: accepting), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
