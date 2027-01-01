import Dispatch
import Foundation
import ShakerMedia
import Testing

/// Exercise the real device callback with a stereo sink, independent of the
/// presence of an SDL driver or hardware in CI.
struct PianoStreamTests {
    private func stream() throws -> PianoStream {
        let buffer = try PCMBuffer(sampleRate: 44_100, channels: 1, samples: [Int16](repeating: 1_000, count: 4_096))
        let voice = try SampleInstrument(buffer: buffer, rootFrequency: 440)
        return try PianoStream([voice], level: 0.5)
    }

    @Test func overlappingRenderDoesNotWaitOrAdvanceTheClock() throws {
        let stream = try stream()
        let running = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            stream.render(frames: 64) { frame, _, _ in
                if frame == 0 {
                    running.signal()
                    // A broken implementation may wait for this block. Keep
                    // a timeout so such a regression fails without hanging CI.
                    _ = resume.wait(timeout: .now() + 5)
                }
            }
            finished.signal()
        }
        try #require(running.wait(timeout: .now() + 5) == .success)
        var silence = 0
        stream.render(frames: 16) { _, l, r in
            if l == 0 && r == 0 { silence += 1 }
        }
        let before = stream.now
        resume.signal()
        #expect(silence == 16)
        #expect(before == 0)
        try #require(finished.wait(timeout: .now() + 5) == .success)
        #expect(stream.now == 64.0 / 44_100)
    }

    @Test func stopDiscardsPendingAttacksAndAFreshTakeFits() throws {
        let stream = try stream()
        for _ in 0..<4 {
            stream.send(.stop)
            for key in 0..<InstrumentPerformance.noteLimit {
                let pending = PianoStream.Event.strike(
                    pitch: 69, slot: 0, voice: key, at: stream.now + 1, elapsed: 0, hold: 1)
                try #require(stream.send(pending))
            }
        }
        stream.send(.stop)
        stream.render(frames: 64) { _, _, _ in }
        let key = PianoStream.Event.strike(pitch: 69, slot: 0, voice: 1, at: stream.now, elapsed: 0, hold: nil)
        try #require(stream.send(key))
        var audible = 0
        stream.render(frames: 256) { _, l, r in if l > 0 && r > 0 { audible += 1 } }
        #expect(audible > 0)
        // Dropped releases cannot leave a stuck voice. Exhaustion queues a
        // panic before accepting subsequent events.
        var overflows = 0
        for _ in 0..<1_100 where !stream.send(.release(2)) { overflows += 1 }
        #expect(overflows == 1)
        stream.render(frames: 512) { _, _, _ in }
        var silent = 0
        stream.render(frames: 44_100) { _, l, r in if l == 0 && r == 0 { silent += 1 } }
        #expect(silent == 44_100)
    }

    @Test func callbacksAfterTeardownFillEveryFrameWithSilence() throws {
        let stream = try stream()
        stream.send(.strike(pitch: 69, slot: 0, voice: 1, at: 0, elapsed: 0, hold: nil))
        stream.render(frames: 16) { _, _, _ in }
        let end = stream.now
        stream.retire()
        var silent = [Int]()
        stream.render(frames: 129) { i, l, r in if l == 0 && r == 0 { silent.append(i) } }
        #expect(silent == Array(0..<129))
        #expect(stream.now == end)
    }
}
