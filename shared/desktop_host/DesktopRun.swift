import Foundation
import Observation

/// A loader may exit before SwiftUI even presents the run cover. Retain
/// its result until acknowledged, stopped, or replaced by another launch.
@MainActor @Observable
final class DesktopRun {
    static let shared = DesktopRun()

    enum State: Equatable {
        case running, closed, failed(Int32)
    }

    private(set) var state = State.closed
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private(set) var log = ""

    func start(loader: URL, reactor: String, project: String) throws {
        stop()
        let process = Process()
        process.executableURL = loader
        process.arguments = [reactor, project]
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            Task { @MainActor in
                guard let self, self.process === finished else { return }
                self.log += "[status] the run's window closed (\(status))\n"
                self.process = nil
                self.state = status == 0 ? .closed : .failed(status)
            }
        }
        try process.run()
        log = "[status] running \(project) in its own window\n"
        self.process = process
        state = .running
    }

    func stop() {
        if let process, process.isRunning { process.terminate() }
        process = nil
        state = .closed
    }
}
