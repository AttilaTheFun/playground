#if canImport(ShakerMedia) && (os(iOS) || os(macOS) || os(Linux))
import ShakerMedia

@MainActor final class PianoOutput {
    private var device: PianoDevice?
    #if os(Linux)
    let keyboard = AuditionKeyboard()
    #endif
    private(set) var fade = 0.32

    var now: Double { device?.stream.now ?? -1 }
    func volume(_ amount: Double) { device?.stream.volume(amount) }
    func stop() { device?.stream.send(.stop) }
    func close() {
        #if os(Linux)
        keyboard.stop()
        #endif
        device = nil
    }

    func prepare(_ instruments: [SampleInstrument], level: Double,
                 action: @escaping @MainActor (String, Int32, Bool) -> Bool) async throws {
        close()
        #if os(Linux)
        // SDL's dummy and disk drivers accept only one open device.
        await LinuxAudio.shared.finish()
        #endif
        try Task.checkCancellation()
        fade = instruments.map(\.release).max() ?? 0.32
        let stream = try PianoStream(instruments, level: level)
        device = try PianoDevice(stream)
        #if os(Linux)
        keyboard.start { code, down, _ in action(code, 0, down) }
        #else
        device?.onStop { [weak self, weak stream] in
            guard let stream, self?.device?.stream === stream else { return }
            _ = action("Blur", 0, false)
        }
        #endif
    }

    func play(pitch: Int, version: Int, at start: Double, voice: Int? = nil,
              elapsed: Double = 0, hold: Double = -1) -> Bool {
        #if os(macOS) || os(iOS)
        guard device?.resume() == true else { return false }
        #endif
        return device?.stream.send(.strike(pitch: pitch, slot: version, voice: voice ?? pitch, at: start,
                                    elapsed: elapsed, hold: hold < 0 ? nil : hold)) == true
    }

    func lift(_ pitch: Int) { device?.stream.send(.release(pitch)) }
}
#endif
