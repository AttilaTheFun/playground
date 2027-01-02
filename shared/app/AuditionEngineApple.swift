#if (os(macOS) || os(iOS)) && canImport(ShakerMedia)
import AVFoundation
import ShakerMedia

@MainActor
final class AuditionOutput {
    // Each play owns its completion, even when retriggering a cached player.
    // A delayed delegate callback must never finish a subsequent play.
    @MainActor
    private final class Playback: NSObject, AVAudioPlayerDelegate {
        let player: AVAudioPlayer
        var finished: Bool?

        init(_ player: AVAudioPlayer) {
            self.player = player
            super.init()
            player.delegate = self
        }

        nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
            Task { @MainActor [weak self] in self?.finished = flag }
        }
    }

    private var cache: [(clip: AuditionClip, player: AVAudioPlayer)] = []
    private var playing: Playback?

    func start(_ clip: AuditionClip) throws {
        let player: AVAudioPlayer
        if let hit = cache.first(where: { $0.clip.matches(clip) }) {
            player = hit.player
        } else {
            let audio = try PCMBuffer(sampleRate: clip.audio.sampleRate, channels: clip.audio.channels,
                                      samples: clip.samples())
            player = try AVAudioPlayer(data: audio.wav())
            if cache.count == 4 { cache.removeFirst() }
            cache.append((clip, player))
        }
        // Seeking within a PCM file whose edges are the selected frames
        // keeps the first partial pass and all later loops on the audio clock.
        var time = Double(clip.offset) / Double(clip.audio.sampleRate)
        if clip.switching, let current = playing?.player {
            time = current.currentTime
            // Playback may have ended while preparing the new version. Let
            // track consume that result instead of replaying from zero.
            guard current.isPlaying else { return }
        }
        stop()
        let playback = Playback(player)
        player.numberOfLoops = clip.repeating ? -1 : 0
        player.currentTime = time
        player.volume = 0
        guard player.play() else { throw MediaFailure.invalidAudio }
        playing = playback
        player.setVolume(1, fadeDuration: min(0.003, player.duration / 4))
    }

    func track(_ clip: AuditionClip, progress: @escaping @MainActor @Sendable (Int) -> Void) async throws {
        guard let playback = playing else { throw MediaFailure.invalidAudio }
        let player = playback.player
        while player.isPlaying {
            try Task.checkCancellation()
            let frame = Int(player.currentTime * Double(clip.audio.sampleRate))
            progress(clip.bounds.lowerBound + min(clip.bounds.count - 1, max(0, frame)))
            try await Task.sleep(for: .milliseconds(16))
        }
        try Task.checkCancellation()
        guard !clip.repeating else { throw MediaFailure.invalidAudio }
        // isPlaying also clears on interruption. Allow the natural-end
        // callback to arrive, otherwise keep the last observed playhead.
        let deadline = ContinuousClock.now + .milliseconds(250)
        while playback.finished == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(16))
        }
        try Task.checkCancellation()
        guard playback.finished == true else { throw MediaFailure.invalidAudio }
        progress(clip.bounds.upperBound)
    }

    func stop() {
        guard let player = playing?.player else { return }
        playing = nil
        player.delegate = nil
        guard player.isPlaying else { player.stop(); return }
        player.setVolume(0, fadeDuration: 0.003)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(4))
            // A quick retrigger may have reused this exact cached player.
            if self?.playing?.player !== player { player.stop() }
        }
    }
}
#endif
