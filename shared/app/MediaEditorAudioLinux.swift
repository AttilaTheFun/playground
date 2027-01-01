#if os(Linux) && canImport(ShakerMedia)
import Glibc
import ShakerMedia

/// The Linux Isomer window already links SDL2. Use the host's queue API
/// directly, with no file, helper executable or application audio callback.
func playPreview(_ audio: PCMBuffer, position: @MainActor @Sendable (Double) -> Void) async throws {
    try await LinuxAudio.shared.play(audio, position: position)
}

private actor LinuxAudio {
    static let shared = LinuxAudio()

    // Resolve only the C functions in the running host. Isomer's Swift
    // window module does not re-export its C headers.
    private func symbol<T>(_ name: String, as type: T.Type) throws -> T {
        guard let address = dlsym(nil, name) else { throw MediaFailure.invalidAudio }
        return unsafeBitCast(address, to: type)
    }

    func play(_ audio: PCMBuffer, position: @MainActor @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        typealias Device = UInt32
        typealias Open = @convention(c) (UnsafePointer<CChar>?, Int32, UnsafeRawPointer,
                                        UnsafeMutableRawPointer?, Int32) -> Device
        typealias Queue = @convention(c) (Device, UnsafeRawPointer?, UInt32) -> Int32
        let initialize = try symbol("SDL_InitSubSystem", as: (@convention(c) (UInt32) -> Int32).self)
        let quit = try symbol("SDL_QuitSubSystem", as: (@convention(c) (UInt32) -> Void).self)
        let open = try symbol("SDL_OpenAudioDevice", as: Open.self)
        let close = try symbol("SDL_CloseAudioDevice", as: (@convention(c) (Device) -> Void).self)
        let queue = try symbol("SDL_QueueAudio", as: Queue.self)
        let remaining = try symbol("SDL_GetQueuedAudioSize", as: (@convention(c) (Device) -> UInt32).self)
        let pause = try symbol("SDL_PauseAudioDevice", as: (@convention(c) (Device, Int32) -> Void).self)

        let audioFlag: UInt32 = 0x10 // SDL_INIT_AUDIO. Leave the window's video and events intact.
        guard initialize(audioFlag) == 0 else { throw MediaFailure.invalidAudio }
        defer { quit(audioFlag) }
        let frames: UInt16 = 256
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
        try Task.checkCancellation()
        // QueueAudio takes a copy. PCMBuffer already bounds the sample count
        // and provides complete, interleaved, native-endian signed frames.
        let result = audio.samples.withUnsafeBytes { queue(device, $0.baseAddress, UInt32($0.count)) }
        guard result == 0 else { throw MediaFailure.invalidAudio }
        pause(device, 0)
        let deadline = ContinuousClock.now + .seconds(audio.duration + 2)
        let byteCount = Double(audio.samples.count * MemoryLayout<Int16>.stride)
        while true {
            let queued = remaining(device)
            guard queued > 0 else { break }
            guard ContinuousClock.now < deadline else { throw MediaFailure.invalidAudio }
            await position(audio.duration * (1 - Double(queued) / byteCount))
            try await Task.sleep(for: .milliseconds(50))
        }
        // An empty queue means the last frames reached SDL's output buffers.
        try await Task.sleep(for: .seconds(2 * Double(frames) / Double(audio.sampleRate)))
    }
}
#endif
