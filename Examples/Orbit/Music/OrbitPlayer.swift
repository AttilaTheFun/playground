#if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
import AVFoundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Feed the native mixer the same interleaved stereo blocks as the browser.
/// AVAudioEngine converts the player's 24 kHz stream to the hardware rate.
@MainActor final class OrbitPlayer: NSObject {
    private enum PlaybackError: Error { case invalidFormat, stopped }
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(
        standardFormatWithSampleRate: Double(OrbitScore.sampleRate), channels: 2
    )
    private var attached = false
    private var pending: [Int16] = []
    private var scheduled = 0
    private var session = 0

    private let suspend: @MainActor () -> Void
    private var active: Bool
    private var interrupted = false
    var available: Bool { active && !interrupted }

    init(suspend: @escaping @MainActor () -> Void) {
        self.suspend = suspend
        #if os(macOS)
        active = NSApplication.shared.isActive
        let resign = NSApplication.didResignActiveNotification
        let resume = NSApplication.didBecomeActiveNotification
        #else
        active = UIApplication.shared.applicationState == .active
        let resign = UIApplication.willResignActiveNotification
        let resume = UIApplication.didBecomeActiveNotification
        #endif
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(resigned(_:)), name: resign, object: nil)
        center.addObserver(self, selector: #selector(activated(_:)), name: resume, object: nil)
        #if os(iOS)
        center.addObserver(self, selector: #selector(interruption(_:)),
                           name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance())
        #endif
    }

    // Inactive views may still receive draws. Drop the hardware queue
    // immediately and wait for a fresh simulation tick in the foreground.
    @objc private func resigned(_ note: Notification) {
        active = false
        suspend()
    }

    @objc private func activated(_ note: Notification) { active = true }

    #if os(iOS)
    @objc private func interruption(_ notification: Notification) {
        guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
        interrupted = type == AVAudioSession.InterruptionType.began.rawValue
        if interrupted { suspend() }
    }
    #endif

    func start() throws {
        guard available else { throw PlaybackError.stopped }
        guard let format else { throw PlaybackError.invalidFormat }
        #if os(iOS)
        let audio = AVAudioSession.sharedInstance()
        if audio.category != .ambient { try audio.setCategory(.ambient) }
        #endif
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

    func submit(_ pcm: [Int16]) throws {
        guard available, engine.isRunning else { throw PlaybackError.stopped }
        guard let format, pcm.count.isMultiple(of: 2) else { return }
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
