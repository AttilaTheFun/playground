#if os(Linux) && canImport(ShakerMedia)
import Glibc
import ShakerMedia

// Resolve only the C functions in the running host. Isomer's Swift
// window module does not re-export its C headers.
func auditionSDL<T>(_ name: String, as type: T.Type) throws -> T {
    guard let address = dlsym(nil, name) else { throw MediaFailure.invalidAudio }
    return unsafeBitCast(address, to: type)
}

@MainActor
final class AuditionOutput {
    func start(_ clip: AuditionClip) throws {}
    func stop() {}

    func track(_ clip: AuditionClip, progress: @escaping @MainActor @Sendable (Int) -> Void) async throws {
        try await LinuxAudio.shared.play(clip, progress: progress)
    }
}

/// Serialize opening and closing the default audio device off the UI
/// thread. A retrigger cancels a previous stream before asking SDL to open.
actor LinuxAudio {
    static let shared = LinuxAudio()
    private var current: Task<Void, Error>?

    func play(_ clip: AuditionClip, progress: @escaping @MainActor @Sendable (Int) -> Void) async throws {
        try Task.checkCancellation()
        let previous = current
        previous?.cancel()
        // Rendering a large waveform can briefly occupy the UI thread.
        // Coalesce progress without delaying the next SDL queue refill.
        let (updates, positions) = AsyncStream<Int>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let task = Task {
            defer { positions.finish() }
            _ = await previous?.result
            try await stream(clip, positions: positions)
        }
        current = task
        try await withTaskCancellationHandler {
            for await frame in updates {
                try Task.checkCancellation()
                guard !task.isCancelled else { break }
                await progress(frame)
            }
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func finish() async {
        let previous = current
        previous?.cancel()
        _ = await previous?.result
    }

    private func stream(_ clip: AuditionClip, positions: AsyncStream<Int>.Continuation) async throws {
        let audio = clip.audio
        try Task.checkCancellation()
        typealias Device = UInt32
        typealias Open = @convention(c) (UnsafePointer<CChar>?, Int32, UnsafeRawPointer,
                                        UnsafeMutableRawPointer?, Int32) -> Device
        typealias Queue = @convention(c) (Device, UnsafeRawPointer?, UInt32) -> Int32
        let initialize = try auditionSDL("SDL_InitSubSystem", as: (@convention(c) (UInt32) -> Int32).self)
        let quit = try auditionSDL("SDL_QuitSubSystem", as: (@convention(c) (UInt32) -> Void).self)
        let open = try auditionSDL("SDL_OpenAudioDevice", as: Open.self)
        let close = try auditionSDL("SDL_CloseAudioDevice", as: (@convention(c) (Device) -> Void).self)
        let queue = try auditionSDL("SDL_QueueAudio", as: Queue.self)
        let remaining = try auditionSDL("SDL_GetQueuedAudioSize", as: (@convention(c) (Device) -> UInt32).self)
        let pause = try auditionSDL("SDL_PauseAudioDevice", as: (@convention(c) (Device, Int32) -> Void).self)

        let audioFlag: UInt32 = 0x10 // SDL_INIT_AUDIO. Leave the window's video and events intact.
        guard initialize(audioFlag) == 0 else { throw MediaFailure.invalidAudio }
        defer { quit(audioFlag) }
        // SDL may wait two device buffers on close. Keep each buffer
        // at or below 8 ms even for low-rate speech, so switching stays quick.
        let frames: UInt16 = audio.sampleRate < 16_000 ? 64 : audio.sampleRate < 32_000 ? 128 : 256
        // SDL_AudioSpec from SDL2/SDL_audio.h. The fixed 16-byte prefix
        // precedes two null pointers (no callback, no user data).
        var spec = [UInt64](repeating: 0, count: 4)
        let device = spec.withUnsafeMutableBytes { bytes in
            bytes.storeBytes(of: Int32(audio.sampleRate), toByteOffset: 0, as: Int32.self)
            let signed16: UInt16 = UInt16(littleEndian: 1) == 1 ? 0x8010 : 0x9010
            bytes.storeBytes(of: signed16, toByteOffset: 4, as: UInt16.self)
            bytes.storeBytes(of: UInt8(audio.channels), toByteOffset: 6, as: UInt8.self)
            bytes.storeBytes(of: frames, toByteOffset: 8, as: UInt16.self)
            return open(nil, 0, bytes.baseAddress!, nil, 0)
        }
        guard device != 0 else { throw MediaFailure.invalidAudio }
        defer { close(device) }
        let samples = clip.samples()
        let channels = audio.channels
        let frameBytes = channels * MemoryLayout<Int16>.size
        let target = max(Int(frames) * 2, audio.sampleRate / 20)
        let ramp = max(1, audio.sampleRate / 400)
        var chunk = [Int16](repeating: 0, count: target * channels)
        var written = 0, consumed = 0
        var lastChange = ContinuousClock.now
        while true {
            try Task.checkCancellation()
            let pending = Int(remaining(device)) / frameBytes
            if written - pending != consumed {
                consumed = written - pending
                lastChange = .now
            } else if lastChange.duration(to: .now) > .seconds(2) {
                throw MediaFailure.invalidAudio
            }
            let count = min(target - pending, clip.repeating ? target : clip.bounds.count - clip.offset - written)
            if count > 0 && pending <= target / 2 {
                // Pack short loops, even one-frame selections, into a
                // single queue write. The hardware owns the timing.
                for n in 0..<count {
                    let index = (clip.offset + written + n) % clip.bounds.count
                    for c in 0..<channels {
                        let value = samples[index * channels + c]
                        chunk[n * channels + c] = written + n < ramp
                            ? Int16(Int(value) * (written + n) / ramp) : value
                    }
                }
                let result = chunk.withUnsafeBytes { queue(device, $0.baseAddress, UInt32(count * frameBytes)) }
                guard result == 0 else { throw MediaFailure.invalidAudio }
                if written == 0 { pause(device, 0) }
                written += count
            }
            if !clip.repeating && consumed + clip.offset == clip.bounds.count { break }
            positions.yield(clip.bounds.lowerBound + (clip.offset + consumed) % clip.bounds.count)
            try await Task.sleep(for: .milliseconds(10))
        }
        // SDL has handed the tail to the output driver.
        try await Task.sleep(for: .seconds(2 * Double(frames) / Double(audio.sampleRate)))
        positions.yield(clip.bounds.upperBound)
    }
}
#endif
