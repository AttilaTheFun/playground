#if canImport(ShakerMedia) && (os(iOS) || os(macOS))
import AVFoundation
import Combine
import ShakerMedia

struct PianoOutputUnavailable: LocalizedError {
    var errorDescription: String? {
        "No audio output is available. Connect headphones or a speaker and reopen the keyboard."
    }
}

final class PianoDevice {
    let stream: PianoStream
    private let engine: AVAudioEngine
    private let node: AVAudioSourceNode
    private var configuration: AnyCancellable?

    // The simulator's session can report a speaker while the engine has
    // zero hardware channels. Preparing that graph can raise an exception.
    private static func hasOutput(_ engine: AVAudioEngine) -> Bool {
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        return hardware.channelCount > 0 && hardware.sampleRate.isFinite && hardware.sampleRate > 0
    }

    init(_ stream: PianoStream) throws {
        let engine = AVAudioEngine()
        guard Self.hasOutput(engine) else { throw PianoOutputUnavailable() }
        self.engine = engine
        self.stream = stream
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)
        else { throw MediaFailure.invalidAudio }
        node = AVAudioSourceNode(format: format) { _, _, frames, buffers in
            let outputs = UnsafeMutableAudioBufferListPointer(buffers)
            guard outputs.count == 2,
                  let left = outputs[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = outputs[1].mData?.assumingMemoryBound(to: Float.self) else { return -1 }
            stream.render(frames: Int(frames)) { i, l, r in
                left[i] = l
                right[i] = r
            }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
        try engine.start()
    }

    @MainActor func onStop(_ stopped: @escaping @MainActor () -> Void) {
        configuration = AuditionLifecycle.watch(engine, stopped: stopped)
    }

    // A route change can stop the audio engine. Wait for an explicit key
    // or playback action before restarting, with no previous voices queued.
    func resume() -> Bool {
        if engine.isRunning { return true }
        guard Self.hasOutput(engine) else { return false }
        do {
            try engine.start()
            return true
        } catch { return false }
    }

    deinit {
        configuration?.cancel()
        engine.stop()
        engine.detach(node)
        stream.retire()
    }
}
#elseif canImport(ShakerMedia) && os(Linux)
import ShakerMedia

/// SDL2 requests interleaved native-endian floats. The stream remains
/// alive until CloseAudioDevice has joined the hardware callback.
final class PianoDevice {
    let stream: PianoStream
    private let device: UInt32
    private let quit: @convention(c) (UInt32) -> Void
    private let close: @convention(c) (UInt32) -> Void
    private static let audio: UInt32 = 0x10 // SDL_INIT_AUDIO

    init(_ stream: PianoStream) throws {
        typealias Open = @convention(c) (UnsafePointer<CChar>?, Int32, UnsafeRawPointer,
                                        UnsafeMutableRawPointer?, Int32) -> UInt32
        typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutablePointer<UInt8>?, Int32) -> Void
        let initialize = try auditionSDL("SDL_InitSubSystem", as: (@convention(c) (UInt32) -> Int32).self)
        let open = try auditionSDL("SDL_OpenAudioDevice", as: Open.self)
        let pause = try auditionSDL("SDL_PauseAudioDevice", as: (@convention(c) (UInt32, Int32) -> Void).self)
        self.quit = try auditionSDL("SDL_QuitSubSystem", as: (@convention(c) (UInt32) -> Void).self)
        self.close = try auditionSDL("SDL_CloseAudioDevice", as: (@convention(c) (UInt32) -> Void).self)
        self.stream = stream
        let render: Callback = { data, bytes, size in
            guard let data, let bytes, size > 0 else { return }
            let output = UnsafeMutableRawPointer(bytes).assumingMemoryBound(to: Float.self)
            let source = Unmanaged<PianoStream>.fromOpaque(data).takeUnretainedValue()
            source.render(frames: Int(size) / 8) { i, l, r in
                output[2 * i] = l
                output[2 * i + 1] = r
            }
        }
        guard initialize(Self.audio) == 0 else { throw MediaFailure.invalidAudio }
        // SDL_AudioSpec in SDL2/SDL_audio.h. A fixed 16-byte prefix
        // followed by SDL_AudioCallback and a pointer to the stream.
        var spec = [UInt64](repeating: 0, count: 4)
        device = spec.withUnsafeMutableBytes { bytes in
            bytes.storeBytes(of: Int32(44_100), as: Int32.self)
            let format: UInt16 = UInt16(littleEndian: 1) == 1 ? 0x8120 : 0x9120
            bytes.storeBytes(of: format, toByteOffset: 4, as: UInt16.self)
            bytes.storeBytes(of: UInt8(2), toByteOffset: 6, as: UInt8.self)
            bytes.storeBytes(of: UInt16(256), toByteOffset: 8, as: UInt16.self)
            bytes.storeBytes(of: render, toByteOffset: 16, as: Callback.self)
            bytes.storeBytes(of: Unmanaged.passUnretained(stream).toOpaque(),
                             toByteOffset: 16 + MemoryLayout<Callback>.size, as: UnsafeMutableRawPointer.self)
            return open(nil, 0, bytes.baseAddress!, nil, 0)
        }
        guard device != 0 else {
            quit(Self.audio)
            throw MediaFailure.invalidAudio
        }
        pause(device, 0)
    }

    deinit {
        guard device != 0 else { return }
        close(device)
        stream.retire()
        quit(Self.audio)
    }
}
#endif
