/// Limit the web surface when drawing starts to starve simulation and
/// audio. Touch coordinates and the separate SwiftUI overlay stay in points.
/// This state belongs to a display, never to a recording or checkpoint.
struct FlightResolution {
    private static let scales = [1.5, 1.0, 0.8, 0.625, 0.5]
    private static let floor = scales.count - 1
    private static let singleCap = 2 // 0.8
    private static let recovery = 7
    private var level = 0
    private var elapsed = 0.0
    private var frames = 0
    private var opening = true
    private var longest = 0.0
    private var headroom = 0
    private var overloaded = 0
    private var restoreAfter = FlightResolution.recovery
    var canReduceSamples = true
    private(set) var singleSample = false
    var scale: Double { Self.scales[level] }

    /// Measure whole windows rather than averaging instantaneous frame rates.
    /// A pause, a switch of mode or a background tab ends the observation.
    mutating func observe(interval: Double, playing: Bool, editing: Bool = false) {
        if !playing || editing || !canReduceSamples {
            if singleSample {
                // Resume the last multisampled scale in menus and the editor.
                singleSample = false
                level = Self.floor
                elapsed = 0
                frames = 0
                headroom = 0
            }
            restoreAfter = Self.recovery
            overloaded = 0
        }
        guard playing, interval > 0, interval < 0.5 else {
            frames = 0
            elapsed = 0
            longest = 0
            headroom = 0
            overloaded = 0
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

        // Keep the softest setting for seriously overloaded devices. Once
        // at the floor, require two more slow windows before changing passes.
        if rate < 26 && (level < Self.floor - 1 || rate < 16) {
            headroom = 0
            if !singleSample && level < Self.floor {
                level += 1
                return
            }
            guard canReduceSamples, !editing, !singleSample || level < Self.floor else { return }
            overloaded += 1
            guard overloaded >= 2 else { return }
            overloaded = 0
            // Spend some of the saving on a sharper surface. The first
            // single-sample draw can stall, so require two slow windows
            // for each step back down as well.
            level = singleSample ? level + 1 : Self.singleCap
            singleSample = true
            return
        }

        overloaded = 0
        guard rate > 48, level > 0 else {
            headroom = 0
            return
        }
        // Restore surface detail up to 0.8 before trying 4x at that size.
        // If 4x falls back before sustaining seven fast windows of its
        // own, wait longer between attempts (7, 14, then 28 windows).
        let restoreSamples = singleSample && level == Self.singleCap
        headroom += 1
        guard headroom >= (restoreSamples ? restoreAfter : Self.recovery) else { return }
        headroom = 0
        if restoreSamples {
            singleSample = false
            restoreAfter = min(restoreAfter * 2, 4 * Self.recovery)
        } else {
            level -= 1
            if !singleSample { restoreAfter = Self.recovery }
        }
    }
}
