#if os(Linux) || os(macOS)
import Foundation
import ShakerWorld

@main
struct OrbitEntry {
    static let usage = """
        Orbit --verify | --record Flight.orbit | --replay Flight.orbit
        Orbit --capture-landing Flight.orbit Miss.orbit
        Orbit --check-landing Miss.orbit [--expect-arrival]
        Capture the first missed landing, then run the printed check.
        Add --expect-arrival to require a safe landing by the end of the take.
        """

    struct InvalidArguments: Error, CustomStringConvertible {
        var description: String { OrbitEntry.usage }
    }

    @MainActor static func main() async {
        do {
            try await run()
        } catch {
            var text = "Orbit  " + String(describing: error)
            if let issue = error as? LocalizedError, let message = issue.errorDescription {
                text = "Orbit  " + message
            }
            FileHandle.standardError.write(Data((text + "\n").utf8))
            exit(1)
        }
    }

    @MainActor static func run() async throws {
        var args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] { print(usage); return }
        if args.first == "--capture-landing" {
            guard args.count == 3 else { throw InvalidArguments() }
            let take = try FlightArchive.read(from: URL(fileURLWithPath: args[1]))
            let test = try LandingTest.replay(take)
            try test.fixture.write(to: URL(fileURLWithPath: args[2]), options: .withoutOverwriting)
            let file = args[2].replacingOccurrences(of: "'", with: "'\\''")
            let package = FileManager.default.fileExists(atPath: "Examples/Orbit/OrbitCommandLine.swift")
                ? " --package-path Examples" : ""
            print("Launch \(test.launch)  •  snapshot \(test.approach)  •  \(test.outcome)  •  replay verified")
            print("swift run\(package) Orbit --check-landing '\(file)'")
            print("To test a fix, add --expect-arrival.")
            return
        }
        if args.first == "--check-landing" {
            guard args.count == 2 || (args.count == 3 && args[2] == "--expect-arrival") else {
                throw InvalidArguments()
            }
            let file = try FlightArchive.readFile(URL(fileURLWithPath: args[1]))
            let test = try LandingTest.check(file, requireArrival: args.count == 3)
            print("Launch \(test.launch)  •  snapshot \(test.approach)  •  \(test.outcome)  •  landing verified")
            return
        }
        #if os(macOS)
        var movie: URL?
        if let i = args.firstIndex(of: "--movie") {
            guard i + 1 < args.count, args[i + 1].lowercased().hasSuffix(".mp4") else {
                throw OrbitIssue("Choose a new MP4 filename with --movie.")
            }
            movie = URL(fileURLWithPath: args[i + 1])
            args.removeSubrange(i...i+1)
        }
        if args == ["--benchmark"] {
            OrbitBenchmark.active = OrbitBenchmark()
            OrbitApp.main()
            return
        }
        if movie == nil && !args.contains("--verify") && !args.contains("--record") && !args.contains("--replay") {
            OrbitApp.main()
            return
        }
        #endif
        let take: Recording<Flight>
        if args.count == 2 && args.first == "--replay" {
            take = try FlightArchive.read(from: URL(fileURLWithPath: args[1]))
        } else if args == ["--verify"] || args.isEmpty || (args.count == 2 && args.first == "--record") {
            take = FlightArchive.demonstration()
            if args.first == "--record" {
                try FlightArchive(take).data().write(to: URL(fileURLWithPath: args[1]), options: .withoutOverwriting)
            }
        } else {
            throw InvalidArguments()
        }
        let world = World(clock: .init(.manual)) { SolarSystem() }
        try world.load(take)
        world.seek(to: take.duration)
        let end = world.state
        world.seek(to: take.launch(before: world.tick))
        world.seek(to: take.duration)
        guard end == world.state,
              args.first == "--replay" || (end.won && end.failures == 0 && end.dawn == 1) else {
            throw RecordingError.incompatible
        }
        print("Orbit  •  \(take.duration) ticks  •  \(take.controls.count) input changes")
        print("\(end.lit.count) voices  •  \(end.failures) falls  •  \(end.hint)  •  rewind verified")
        #if os(macOS)
        if let movie {
            guard (1...60 * Flight.tickRate).contains(take.duration) else {
                throw OrbitIssue("For longer takes, mark a clip in Theater.")
            }
            var percent = 0
            try await FilmRenderer.export(take, clip: 0...take.duration, rig: TheaterRig(directed: true),
                                          sound: true, to: movie) { fraction in
                let step = Int(fraction * 10)
                if step > percent {
                    percent = step
                    print("Rendered \(step * 10)%")
                }
            }
        }
        #endif
    }
}
#endif
