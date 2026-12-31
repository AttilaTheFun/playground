import Foundation

/// Runtime-owned voices and a single stream of PCM. Transport, device and
/// the flight timeline can stop independently (e.g. a silent theater seek).
@MainActor final class AudioOutput {
    private var score = OrbitScore()
    private var pcm = [Int16]()
    private var startup = AudioStartup()
    #if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
    private lazy var player = OrbitPlayer { [weak self] in self?.stop() }
    #endif

    var webReady: Bool { startup.webReady }

    func step(_ flight: Flight, tour: Bool = false, interval: Double = 0) {
        #if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
        guard player.available else { return }
        #endif
        if !startup.live {
            guard startup.begin(at: ProcessInfo.processInfo.systemUptime, start: {
                #if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
                try player.start()
                #endif
            }) else { return }
            // Resume at the current frame without replaying any missed PCM.
            if flight.tick <= 1 { score = OrbitScore() } else { score.reset(to: flight) }
        }
        score.follow(flight)
        score.render(frames: OrbitScore.framesPerTick, into: &pcm)
        if pcm.count >= 2 * AudioStartup.framesPerBuffer { send(tour: tour, interval: interval) }
    }

    func stop() {
        #if os(WASI)
        _ = flushFade()
        #elseif os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
        guard startup.stop() else { return }
        player.stop()
        #else
        _ = startup.stop()
        #endif
        pcm.removeAll(keepingCapacity: true)
    }

    #if os(WASI)
    func flushFade() -> Bool {
        startup.prepareFade(score: &score, pcm: &pcm)
        if !pcm.isEmpty { send(keepOnFailure: true) }
        return pcm.isEmpty
    }
    #endif

    private func send(tour: Bool = false, interval: Double = 0, keepOnFailure: Bool = false) {
        #if os(WASI)
        let samples = pcm.withUnsafeBytes { Data($0).base64EncodedString() }
        let limit = AudioStartup.webStartLimit(frames: pcm.count / 2)
        let lead = startup.leadForWeb(tour: tour, interval: interval)
        let accepted = platformView?.submit(samples: samples, rate: Double(OrbitScore.sampleRate),
                                            lead: lead, limit: limit)
        startup.submittedWebBuffer(accepted: accepted == true)
        if keepOnFailure && accepted != true { return }
        #elseif os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
        do { try player.submit(pcm) }
        catch {
            startup.lostDevice(at: ProcessInfo.processInfo.systemUptime)
            player.stop()
        }
        #endif
        pcm.removeAll(keepingCapacity: true)
    }
}
