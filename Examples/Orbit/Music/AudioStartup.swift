/// A single transport session gets an initial attempt and three retries.
/// Use monotonic seconds so a seek, a time bubble or a frame catching up
/// several simulation ticks cannot cause a burst of device starts.
struct AudioStartup {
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
            if failures < Self.delays.count { retryAt = now + Self.delays[failures] }
            failures += 1
        }
        return live
    }

    /// Even a failed start can leave the native mixer attached.
    mutating func stop() -> Bool {
        defer { self = AudioStartup() }
        return live || failures > 0
    }
}
