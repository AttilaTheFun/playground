#if os(macOS)
import Foundation
import Metal
import ShakerWorld

/// `Orbit --benchmark` plays the same controls that the title offers. Time the
/// regular presentation path at command submission, never an offscreen loop.
@MainActor final class OrbitBenchmark {
    static var active: OrbitBenchmark?

    private let launch = ProcessInfo.processInfo.systemUptime
    private var firstFrame: Double?
    private var start: Double?
    private var last: Double?
    private var samples = [Double]()
    private var stops = [String]()
    private var finished = false
    private var gpuErrors = 0
    private var audioBlocks = 0
    private var audioCallbacks = 0

    init() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(115))
            if let self, !self.finished { self.fail("Timed out waiting for Dawn") }
        }
    }

    func fail(_ reason: String) -> Never {
        FileHandle.standardError.write(Data(("Orbit benchmark failed  " + reason + "\n").utf8))
        exit(1)
    }

    func scheduled() { audioBlocks += 1 }
    func played() { audioCallbacks += 1 }

    func observe(_ command: any MTLCommandBuffer) {
        command.addCompletedHandler { [weak self] buffer in
            guard buffer.status != .completed else { return }
            Task { @MainActor [weak self] in self?.gpuErrors += 1 }
        }
    }

    func submitted(_ frame: ViewportFrame, world: Expedition, lens: OrbitLens) {
        guard !finished else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let first = firstFrame ?? now
        firstFrame = first
        guard let start else {
            if now - first > 1 {
                self.start = now
                last = now
                lens.start(world, guided: true)
            }
            return
        }
        if let last { samples.append((now - last) * 1_000) }
        last = now
        let name = world.state.objective.rawValue
        if stops.last != name { stops.append(name) }
        guard lens.stage == .complete else { return }
        finished = true
        guard world.state.won, world.state.lit.count == 6, world.state.failures == 0 else {
            fail("Incomplete flight")
        }
        let width = frame.texture.width
        let height = frame.texture.height
        let device = frame.device.name
        let duration = now - start
        let ticks = world.tick
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard !samples.isEmpty, gpuErrors == 0 else { fail("Invalid GPU submission") }
            let sorted = samples.sorted()
            func at(_ fraction: Double) -> Double {
                sorted[max(0, Int(ceil(Double(sorted.count) * fraction)) - 1)]
            }
            let result: [String: Any] = [
                "gpu": device, "width": width, "height": height, "firstSubmitMs": (first - launch) * 1_000,
                "flightSeconds": duration, "ticks": ticks, "stages": stops, "voices": 6,
                "frames": samples.count, "medianMs": at(0.5), "p95Ms": at(0.95), "p99Ms": at(0.99),
                "maxMs": at(1), "intervalsMs": samples, "gpuErrors": gpuErrors,
                "stereoBlocks": audioBlocks, "stereoCompletions": audioCallbacks
            ]
            do {
                var out = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
                out.append(10)
                FileHandle.standardOutput.write(out)
            } catch { fail(String(describing: error)) }
            exit(0)
        }
    }
}
#endif
