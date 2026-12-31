#if os(macOS) && canImport(ShakerWorkspace)
import Foundation

/// Fixed tool paths and arguments chosen by the exporter. Run outside the
/// checkout, with no inherited tool, plug-in or credential configuration.
enum ProjectExportTool {
    case apple, android

    private var recovery: String {
        switch self {
        case .apple: "Check the installed SDK or open the exported sources in Xcode."
        case .android: "Check JDK 17 and Android SDK 35 or export an Android Studio project."
        }
    }

    struct Problem: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    @discardableResult
    func run(_ path: String, _ args: [String], in stage: URL) throws -> String {
        try Task.checkCancellation()
        let log = stage.appendingPathComponent(UUID().uuidString)
        try Data().write(to: log, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        task.currentDirectoryURL = stage
        task.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": stage.path,
                            "CFFIXED_USER_HOME": stage.path, "TMPDIR": stage.path + "/"]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = output
        task.standardError = output
        do { try task.run() } catch {
            throw Problem(message: "The build tools are unavailable. " + recovery)
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 180
        while task.isRunning {
            if Task.isCancelled || ProcessInfo.processInfo.systemUptime > deadline {
                task.terminate()
                try Task.checkCancellation()
                throw Problem(message: "The build took too long. " + recovery)
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        let reader = try FileHandle(forReadingFrom: log)
        defer { try? reader.close() }
        let text = String(decoding: try reader.read(upToCount: 1_500) ?? Data(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard task.terminationStatus == 0 else {
            throw Problem(message: "Build failed. " + recovery + "\n" + text)
        }
        return text
    }
}
#endif
