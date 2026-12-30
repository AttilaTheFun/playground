import Foundation

extension Juicebox {
    /// Run on Linux *after* juicebox-ci down. Status alone only tests the
    /// boot leader. A worker thread can outlive that process (Shireworks #782).
    /// Read executable names only, never arguments or environment.
    static func ended(proc: String = "/proc", patience: TimeInterval = 30) throws {
        let files = FileManager.default
        let deadline = Date().addingTimeInterval(patience)
        repeat {
            guard (try? files.destinationOfSymbolicLink(atPath: proc + "/1/exe")) != nil else {
                throw Failure("Cannot check whether juicebox ended")
            }
            var running = false
            for id in try files.contentsOfDirectory(atPath: proc) where Int(id) != nil {
                let tasks = proc + "/" + id + "/task"
                for thread in (try? files.contentsOfDirectory(atPath: tasks)) ?? [] {
                    guard let path = try? files.destinationOfSymbolicLink(atPath: tasks + "/" + thread + "/exe") else { continue }
                    let name = path.split(separator: "/").last ?? ""
                    if name.hasPrefix("darling") || name == "mldr" || name == "mldr (deleted)" || path.contains("/juicebox/") {
                        running = true
                    }
                }
            }
            if !running { return }
            guard Date() < deadline else { throw Failure("juicebox is still running") }
            Thread.sleep(forTimeInterval: 1)
        } while true
    }
}
