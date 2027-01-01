#if canImport(ShakerMedia)
import Foundation
import ShakerMedia

/// All positions are frame offsets in the original audio, including while
/// looping. Pausing stops the output; the caller retains the last position.
@MainActor
final class AuditionEngine {
    private let output = AuditionOutput()
    private var tracking: Task<Void, Never>?

    deinit { tracking?.cancel() }

    func play(_ audio: PCMBuffer, from frame: Int, loop: Range<Int>?, switching: Bool = false,
              progress: @escaping @MainActor @Sendable (Int) -> Void,
              ended: @escaping @MainActor @Sendable (String?) -> Void) {
        tracking?.cancel()
        tracking = nil
        // A version switch keeps the old voice alive until the new buffer
        // is ready. The audio clock can advance during UI work and decoding.
        if !switching { output.stop() }
        let clip = AuditionClip(audio, from: frame, loop: loop, switching: switching)
        let failure = "Couldn’t play the sound. Check the audio output and try Play again."
        do {
            // Web Audio needs the original button or keyboard gesture.
            try output.start(clip)
        } catch {
            output.stop()
            ended(error is AuditionUnavailable ? "Audition playback isn’t available on this platform." : failure)
            return
        }
        tracking = Task { [weak self, output] in
            var issue: String?
            do {
                try Task.checkCancellation()
                try await output.track(clip) { frame in
                    if !Task.isCancelled { progress(frame) }
                }
            } catch {
                issue = failure
            }
            // A previous task may unwind after another button press. Only
            // the current one can stop the device or notify the caller.
            guard let self else { output.stop(); return }
            guard !Task.isCancelled else { return }
            output.stop()
            self.tracking = nil
            ended(issue)
        }
        progress(clip.first)
    }

    func stop() {
        tracking?.cancel()
        tracking = nil
        output.stop()
    }
}

/// Hardware loops the selected PCM itself, never a timer or a sequence of
/// callback-triggered restarts. Seeking doesn't change the cached audio.
struct AuditionClip: Sendable {
    let audio: PCMBuffer
    let bounds: Range<Int>
    let repeating: Bool
    let switching: Bool
    let first: Int

    init(_ audio: PCMBuffer, from frame: Int, loop: Range<Int>?, switching: Bool = false) {
        self.audio = audio
        self.switching = switching
        let full = 0..<audio.frameCount
        let region = loop?.clamped(to: full) ?? full
        repeating = loop != nil && !region.isEmpty
        bounds = repeating ? region : full
        first = bounds.contains(frame) ? frame : bounds.lowerBound
    }

    var offset: Int { first - bounds.lowerBound }

    func matches(_ clip: Self) -> Bool {
        bounds == clip.bounds && repeating == clip.repeating && audio == clip.audio
    }

    func samples() -> [Int16] {
        let channels = audio.channels
        let lo = bounds.lowerBound * channels, hi = bounds.upperBound * channels
        var result = Array(audio.samples[lo..<hi])
        // Smooth a discontinuous loop join in place, retaining every frame
        // and leaving continuous loops and the saved samples untouched.
        let ramp = min(audio.sampleRate / 1000, bounds.count / 4)
        guard ramp > 1 else { return result }
        for channel in 0..<channels {
            let last = result.count - channels + channel
            let a = Int(result[channel]), b = Int(result[last])
            if repeating {
                let step = max(abs(a - Int(result[channel + channels])), abs(b - Int(result[last - channels])))
                guard abs(a - b) > max(32, 2 * step) else { continue }
            }
            for n in 0..<ramp {
                let weight = Double(ramp - n) / Double(ramp)
                let i = channel + n * channels, j = last - n * channels
                if repeating {
                    let correction = Int((Double(b - a) * 0.5 * weight * weight).rounded())
                    result[i] = Int16(clamping: Int(result[i]) + correction)
                    result[j] = Int16(clamping: Int(result[j]) - correction)
                } else {
                    result[j] = Int16(Double(result[j]) * (1 - weight))
                }
            }
        }
        return result
    }
}

private struct AuditionUnavailable: Error {}

#if !os(macOS) && !os(iOS) && !os(WASI) && !os(Linux)
@MainActor
private final class AuditionOutput {
    func start(_ clip: AuditionClip) throws { throw AuditionUnavailable() }
    func track(_ clip: AuditionClip, progress: @escaping @MainActor @Sendable (Int) -> Void) async throws {}
    func stop() {}
}
#endif
#endif
