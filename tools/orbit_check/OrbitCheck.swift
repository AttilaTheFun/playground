import ArgumentParser
import Foundation

@main
struct OrbitCheck: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "orbit-check", abstract: "Check Orbit in SwiftPM and Chromium.")
    @Option(help: "The Orbit executable built by SwiftPM.") var orbit: String
    @Option(help: "The directory produced by //Examples/Orbit:web_site.") var site: String
    @Option(help: "Chrome for Testing (defaults to CHROME or Chromium on PATH).") var chrome: String?
    @Flag(help: "Also fly from the Meadow to dawn using only the portrait touch controls.") var pilot = false
    @Flag(help: "Also watch a complete landscape flight.") var tour = false

    func run() throws {
        // Chromium adds its profile lock socket to TMPDIR. A runner's nested
        // scratch path can put that over Linux's 108-byte socket path limit.
        let work = URL(fileURLWithPath: "/tmp/orbit-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: work) }
        try RecordingCheck(executable: URL(fileURLWithPath: orbit)).verify(in: work)
        let browser = try Chrome(path: chromePath(), site: Site(root: URL(fileURLWithPath: site)), work: work)
        defer { browser.close() }
        try BrowserFlight(page: browser).run(pilot: pilot, tour: tour)
    }

    private func chromePath() throws -> String {
        if let chrome { return chrome }
        let env = ProcessInfo.processInfo.environment
        let bins = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        let paths = ["CHROME", "CDP_CHROME", "CHROMIUM"].compactMap { env[$0] }
            + ["/opt/chrome/chrome"]
            + bins.flatMap { bin in ["google-chrome", "chromium", "chrome"].map { bin + "/" + $0 } }
        guard let chrome = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw ValidationError("Pass --chrome or set CHROME")
        }
        return chrome
    }
}

struct RecordingCheck {
    let executable: URL

    func verify(in work: URL) throws {
        let file = work.appendingPathComponent("Flight.orbit")
        let recorded = try run("--record", file)
        let archive = try Data(contentsOf: file)
        let replayed = try run("--replay", file)
        guard recorded == replayed, try Data(contentsOf: file) == archive,
              var take = try JSONSerialization.jsonObject(with: archive) as? Object,
              take["tickRate"] as? Int == 120, let ticks = take["ticks"] as? Int, ticks > 120,
              let controls = take["controls"] as? [Object], controls.count > 1, controls.first?["time"] as? Int == 0,
              matches(recorded, ticks: ticks, controls: controls.count, voices: 6) else {
            throw Failure("Record and replay disagreed, or the tour failed: \(recorded.prefix(300))")
        }
        // A replay that ignored its argument and played the demonstration
        // again would match too. Give it only the beginning of that flight.
        take["ticks"] = 1
        take["controls"] = [controls[0]]
        let short = work.appendingPathComponent("Start.orbit")
        try JSONSerialization.data(withJSONObject: take).write(to: short, options: .withoutOverwriting)
        let start = try run("--replay", short)
        guard matches(start, ticks: 1, controls: 1, voices: 1) else {
            throw Failure("Orbit did not replay the shorter take")
        }
        print(recorded.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func matches(_ output: String, ticks: Int, controls: Int, voices: Int) -> Bool {
        let fields = output.split { $0 == "•" || $0.isNewline }.map { $0.trimmingCharacters(in: .whitespaces) }
        return fields.count == 7 && fields.prefix(5) == [
            "Orbit", "\(ticks) ticks", "\(controls) input changes", "\(voices) voices", "0 falls",
        ] && fields.last == "rewind verified"
    }

    private func run(_ operation: String, _ file: URL) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = [operation, file.path]
        process.standardOutput = output
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationReason == .exit && process.terminationStatus == 0 else {
            throw Failure("Orbit \(operation) failed with status \(process.terminationStatus)")
        }
        return String(decoding: data, as: UTF8.self)
    }
}
