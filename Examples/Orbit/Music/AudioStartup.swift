/// A single transport session gets an initial attempt and three retries.
/// Use monotonic seconds so a seek, a time bubble or a frame catching up
/// several simulation ticks cannot cause a burst of device starts.
struct AudioStartup {
    static let framesPerBuffer = 4 * OrbitScore.framesPerTick

    // Bound the end of the queue to two 100 ms simulation batches, including
    // the incoming block. The fade can include up to three leftover ticks.
    static func webStartLimit(frames: Int) -> Double {
        0.200 - Double(frames) / Double(OrbitScore.sampleRate)
    }

    // Start with room for a slow render. After an underrun, restart sooner
    // so even four closely spaced 33 ms blocks fit. Contiguous audio uses
    // the previous block's end and never incurs another startup delay.
    private(set) var webLead = 0.088
    private(set) var webReady = false
    private static let restartLead = 0.060

    func leadForWeb(tour: Bool, interval: Double = 0) -> Double {
        guard tour else { return webLead }
        if webReady { return 0.020 } // Leave room for a fourth catch-up block.
        // With at least two blocks in this update, 60 ms still queues more
        // music than an ordinary single-block start with 88 ms of lead.
        let twoBlocks = Double(2 * Self.framesPerBuffer) / Double(OrbitScore.sampleRate)
        return interval >= twoBlocks && interval < 0.5 ? Self.restartLead : webLead
    }

    mutating func submittedWebBuffer(accepted: Bool = true) {
        guard live else { return } // The final fade is sent after stop().
        webReady = accepted
        if accepted { webLead = Self.restartLead }
    }

    private static let delays = [0.25, 0.5, 1.0]
    private var failures = 0
    private var retryAt = 0.0
    private(set) var live = false

    mutating func begin(at now: Double, start: () throws -> Void) -> Bool {
        if live { return true }
        guard failures <= Self.delays.count, now >= retryAt else { return false }
        do {
            try start()
            live = true
        } catch {
            failed(at: now)
        }
        return live
    }

    /// The engine can stop without a transport change. Charge that loss
    /// to the same retry budget as a start that throws.
    mutating func lostDevice(at now: Double) {
        guard live else { return }
        live = false
        failed(at: now)
    }

    private mutating func failed(at now: Double) {
        if failures < Self.delays.count { retryAt = now + Self.delays[failures] }
        failures += 1
    }

    /// Even a failed start can leave the native mixer attached.
    mutating func stop() -> Bool {
        defer { self = AudioStartup() }
        return live || failures > 0
    }

    /// A catch-up frame can fill the web queue. If the last buffer needs
    /// another draw to fit, keep the exact tail including any partial tick batch.
    mutating func prepareFade(score: inout OrbitScore, pcm: inout [Int16]) {
        guard stop() else { return }
        score.fadeOut()
        score.render(frames: Self.framesPerBuffer, into: &pcm)
    }
}
