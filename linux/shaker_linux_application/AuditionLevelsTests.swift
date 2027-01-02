import ShakerMedia
import Testing

struct AuditionLevelsTests {
    @Test func measuresOriginalAndMatchesPlaybackCopiesOnly() async throws {
        let original = try PCMBuffer(sampleRate: 44_100, channels: 2, samples: [.min, 0, 0, 8192])
        let quiet = try PCMBuffer(sampleRate: 44_100, channels: 2, samples: [-16384, 0, 0, 4096])
        let silence = try PCMBuffer(sampleRate: 44_100, channels: 2, samples: [0, 0, 0, 0])
        let single = try await AuditionLevels.prepare([original])
        #expect(single.playback == [original])
        #expect(single.peaks == [1, 0.25])
        let group = try await AuditionLevels.prepare([original, quiet, silence])
        #expect(group.peaks == [1, 0.5])
        #expect(group.playback[0] == group.playback[1])
        #expect(group.playback[1].samples == [-32767, 0, 0, 8192])
        #expect(quiet.samples == [-16384, 0, 0, 4096])
        #expect(group.playback[2] == silence)
    }

    @MainActor @Test func cancelledWorkCannotPublishIntoANewPlayer() async throws {
        let voice = try PCMBuffer(sampleRate: 48_000, channels: 1, samples: [1000, -1000])
        let stale = Task { try await AuditionLevels.prepare([voice, voice]) }
        stale.cancel()
        await #expect(throws: CancellationError.self) { try await stale.value }
        let current = try await AuditionLevels.prepare([voice])
        #expect(current.playback == [voice])
    }
}
