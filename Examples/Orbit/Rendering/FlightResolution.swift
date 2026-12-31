/// Limit the web surface when drawing starts to starve simulation and
/// audio. Touch coordinates and the separate SwiftUI overlay stay in points.
/// This state belongs to a display, never to a recording or checkpoint.
struct FlightResolution {
    private static let scales = [1.5, 1.0, 0.8, 0.625, 0.5]
    private var level = 0
    private var elapsed = 0.0
    private var frames = 0
    private var opening = true
    private var longest = 0.0
    private var headroom = 0
    var scale: Double { Self.scales[level] }

    /// Measure whole windows rather than averaging instantaneous frame rates.
    /// A pause, a switch of mode or a background tab ends the observation.
    mutating func observe(interval: Double, playing: Bool) {
        guard playing, interval > 0, interval < 0.5 else {
            frames = 0
            elapsed = 0
            longest = 0
            headroom = 0
            return
        }
        frames += 1
        elapsed += interval
        let rate: Double
        if opening {
            // Catch a slow start before the first transfer. Ignore the
            // longest interval so a single launch stall cannot lower detail.
            longest = max(longest, interval)
            guard elapsed >= 0.4, frames >= 4 else { return }
            rate = Double(frames - 1) / (elapsed - longest)
            opening = false
        } else {
            guard elapsed >= 1 else { return }
            rate = Double(frames) / elapsed
        }
        frames = 0
        elapsed = 0

        // Step down before a 100 ms stall costs a simulation update. Keep
        // the last, softest setting for seriously overloaded devices.
        if rate < 26, level < Self.scales.count - 1 {
            if level < Self.scales.count - 2 || rate < 16 { level += 1 }
            headroom = 0
        } else if rate > 48, level > 0 {
            // Restoring detail needs sustained headroom. Otherwise a device
            // near 30 Hz would recreate its rendering targets every second.
            headroom += 1
            if headroom >= 7 { level -= 1; headroom = 0 }
        } else {
            headroom = 0
        }
    }
}
