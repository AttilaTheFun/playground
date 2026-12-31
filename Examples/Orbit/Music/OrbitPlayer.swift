#if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
import AVFoundation

/// Feed the native mixer the same interleaved stereo blocks as the browser.
/// AVAudioEngine converts the player's 24 kHz stream to the hardware rate.
@MainActor final class OrbitPlayer {
    private enum PlaybackError: Error { case invalidFormat }
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(
        standardFormatWithSampleRate: Double(OrbitScore.sampleRate), channels: 2
    )
    private var attached = false
    private var pending: [Int16] = []
    private var scheduled = 0
    private var session = 0

    func start() throws {
        guard let format else { throw PlaybackError.invalidFormat }
        if !attached {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            attached = true
        }
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    func submit(_ pcm: [Int16]) {
        guard let format, engine.isRunning, pcm.count.isMultiple(of: 2) else { return }
        pending.append(contentsOf: pcm)
        let frames = pending.count / 2
        guard frames >= 4 * OrbitScore.framesPerTick else { return }
        defer { pending.removeAll(keepingCapacity: true) }
        // Drop catch-up audio instead of building a backlog after a stall.
        guard scheduled < OrbitScore.sampleRate / 4,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channels = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames {
            channels[0][i] = Float(pending[i * 2]) / 32768
            channels[1][i] = Float(pending[i * 2 + 1]) / 32768
        }
        #if os(macOS)
        OrbitBenchmark.active?.scheduled()
        #endif
        scheduled += frames
        let ticket = session
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.session == ticket else { return }
                #if os(macOS)
                OrbitBenchmark.active?.played()
                #endif
                self.scheduled -= frames
            }
        }
        if !player.isPlaying { player.play() }
    }

    func stop() {
        session += 1
        if attached { player.stop() }
        engine.stop()
        pending.removeAll(keepingCapacity: true)
        scheduled = 0
    }
}
#endif
