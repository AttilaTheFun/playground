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
        let recordings = RecordingCheck(executable: URL(fileURLWithPath: orbit))
        try recordings.verify(in: work)
        let downloads = work.appendingPathComponent("downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: false)
        let browser = try Chrome(path: chrome ?? Chrome.executable(), site: Site(root: URL(fileURLWithPath: site)), work: work)
        defer { browser.close() }
        try BrowserFlight(page: browser, downloads: downloads).run(pilot: pilot, tour: tour)
        if pilot { try recordings.verifyLanding(in: downloads) }
        try recordings.verifyRemix(in: downloads)
        try recordings.verifyAnalog(in: downloads)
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

    func verifyRemix(in downloads: URL) throws {
        // The game writes a stored ZIP. Check the public download without
        // extracting or executing sources. OrbitTests covers the full reader.
        let zip = try Data(contentsOf: downloads.appendingPathComponent("Orbit-Swift.zip"))
        let required = [
            "Examples/Package.swift", "Examples/LICENSE", "Examples/OrbitCredits.txt",
            "Examples/Orbit/Abilities/Gravity.swift", "Examples/Orbit/Abilities/OpeningSettings.swift",
            ".init(property: .gravity, value: 40.0, planet: .meadow),",
            ".init(property: .orbitRadius, value: 2.5, planet: .meadow),",
            ".init(property: .walkSpeed, value: 1.0, planet: .meadow),",
        ]
        guard zip.starts(with: [80, 75, 3, 4]), zip.suffix(22).starts(with: [80, 75, 5, 6]),
              required.allSatisfy({ zip.range(of: Data($0.utf8)) != nil }) else {
            throw Failure("The downloaded Swift ZIP is missing Orbit sources or inspector settings")
        }

        let file = downloads.appendingPathComponent("Remix.orbit")
        guard let take = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? Object,
              take["tickRate"] as? Int == 120, let ticks = take["ticks"] as? Int, ticks > 3,
              let controls = take["controls"] as? [Object] else { throw Failure("Invalid remix take") }
        let adjustments = controls.filter { ($0["value"] as? Object)?["tune"] != nil }
        let settings = [("gravity", 40.0), ("orbitRadius", 2.5), ("walkSpeed", 1.0)]
        guard adjustments.count == settings.count else { throw Failure("Expected exactly three recorded adjustments") }
        for (tick, expected) in settings.enumerated() {
            let sample = adjustments[tick]
            guard sample["time"] as? Int == tick, let input = sample["value"] as? Object,
                  let tuning = input["tune"] as? Object, tuning["planet"] as? Int == 0,
                  tuning["property"] as? String == expected.0, tuning["value"] as? Double == expected.1 else {
                throw Failure("Wrong remix setting at tick \(tick)")
            }
        }
        guard try matches(run("--replay", file), ticks: ticks, controls: controls.count, voices: 1) else {
            throw Failure("Orbit did not replay and rewind the downloaded remix")
        }
        print("Orbit's Swift ZIP, shared flight and replay kept gravity, orbit radius and walk speed.")
    }

    func verifyAnalog(in downloads: URL) throws {
        let first = try run("--replay", downloads.appendingPathComponent("Analog.orbit"))
        let packed = try run("--replay", downloads.appendingPathComponent("Packed.orbit"))
        guard first == packed, first.contains("360 input changes") else {
            throw Failure("Native replay of the packed flight differed from its original")
        }
    }

    func verifyLanding(in downloads: URL) throws {
        let landing = downloads.appendingPathComponent("Landing.orbit")
        let input = downloads.appendingPathComponent("Overshoot.orbit")
        let capture = downloads.appendingPathComponent("Headless.orbit")
        let report = try run("--check-landing", landing)
        _ = try run("--capture-landing", input, [capture.path])
        guard report.contains("tide@"), report.contains("landing verified"),
              try Data(contentsOf: landing) == Data(contentsOf: capture),
              try run("--replay", landing).contains("0 falls") else {
            throw Failure("Theater and the headless check disagreed on the landing")
        }
        print("Browser and headless landing tests match. \(report.trimmingCharacters(in: .whitespacesAndNewlines))")
    }

    private func run(_ operation: String, _ file: URL, _ arguments: [String] = []) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = [operation, file.path] + arguments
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
