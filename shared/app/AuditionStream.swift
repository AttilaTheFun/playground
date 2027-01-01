#if canImport(ShakerMedia) && (os(iOS) || os(macOS) || os(Linux))
import ShakerMedia
import Synchronization

/// One hardware callback owns the mixer. Neither the callback nor a key
/// press waits for the other to finish rendering a block. When an event
/// arrives during a handoff it starts on the following hardware block.
final class PianoStream: Sendable {
    enum Event: Sendable {
        case strike(pitch: Int, slot: Int, voice: Int, at: Double, elapsed: Double, hold: Double?)
        case release(Int)
        case stop
    }

    private struct Commands: Sendable {
        static let limit = 2 * InstrumentPerformance.noteLimit + 64
        // Both mailboxes are full-sized before audio starts. The render
        // thread swaps their storage and reads the occupied prefix only.
        var events = [Event](repeating: .stop, count: limit)
        var count = 0
        var level: Double
    }

    private struct Driver: Sendable {
        var mixer: InstrumentMixer
        var pending: Commands
    }

    private let commands: Mutex<Commands>
    private let driver: Mutex<Driver?>
    private let time = Atomic<UInt64>(0)
    var now: Double { Double(bitPattern: time.load(ordering: .relaxed)) }

    init(_ instruments: [SampleInstrument], level: Double) throws {
        var mixer = try InstrumentMixer(instruments: instruments)
        mixer.volume = level
        commands = Mutex(Commands(level: level))
        driver = Mutex(Driver(mixer: mixer, pending: Commands(level: level)))
    }

    func volume(_ level: Double) { commands.withLock { $0.level = level } }

    @discardableResult func send(_ event: Event) -> Bool {
        commands.withLock { queue in
            if case .stop = event { queue.count = 0 }
            guard queue.count < Commands.limit else {
                queue.events[0] = .stop
                queue.count = 1
                return false
            }
            queue.events[queue.count] = event
            queue.count += 1
            return true
        }
    }

    /// Only the owner retiring this device may wait for the active render.
    /// Release all sample storage here even if a platform retains a reference
    /// to the callback for longer than the engine that installed it.
    func retire() {
        driver.withLock { $0 = nil }
    }

    func render(frames: Int, write: (Int, Float, Float) -> Void) {
        guard frames > 0 else { return }
        let rendered = driver.withLockIfAvailable { owner in
            guard owner != nil else { return false }
            mix(&owner!, frames: frames, write: write)
            return true
        }
        // A callback overlapping teardown or another callback must not
        // wait for either. Always initialize the complete output block.
        if rendered != true {
            for i in 0..<frames { write(i, 0, 0) }
        }
    }

    private func mix(_ state: inout Driver, frames: Int, write: (Int, Float, Float) -> Void) {
        commands.withLockIfAvailable { queue in
            state.mixer.volume = queue.level
            if queue.count > 0 {
                swap(&state.pending.events, &queue.events)
                state.pending.count = queue.count
                queue.count = 0
            }
        }
        for i in 0..<state.pending.count {
            switch state.pending.events[i] {
            case let .strike(pitch, slot, voice, at, elapsed, hold):
                state.mixer.strike(pitch, instrument: slot, voice: voice, at: at, elapsed: elapsed, hold: hold)
            case .release(let voice): state.mixer.release(voice: voice)
            case .stop: state.mixer.silence()
            }
        }
        state.pending.count = 0
        state.mixer.render(frames: frames, write: write)
        time.store(state.mixer.time.bitPattern, ordering: .relaxed)
    }
}
#endif
