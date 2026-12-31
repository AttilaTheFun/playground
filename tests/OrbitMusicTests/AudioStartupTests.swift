import Testing

private enum DeviceFailure: Error { case unavailable }

@Test func aFullMovieQueueRetriesThePartialBufferAndFadeExactlyOnce() {
    var startup = AudioStartup()
    _ = startup.begin(at: 0) {}
    var score = OrbitScore()
    score.follow(Flight())
    var pcm = [Int16]()
    score.render(frames: 3 * OrbitScore.framesPerTick, into: &pcm)
    let partial = pcm
    startup.prepareFade(score: &score, pcm: &pcm)
    #expect(pcm.starts(with: partial))
    #expect(pcm.count == partial.count + 2 * AudioStartup.framesPerBuffer)
    #expect(pcm.suffix(200).allSatisfy { $0 == 0 })
    let queued = pcm
    startup.prepareFade(score: &score, pcm: &pcm)
    #expect(pcm == queued)
    pcm.removeAll()
    startup.prepareFade(score: &score, pcm: &pcm)
    #expect(pcm.isEmpty)
}

@Test func webAudioStaysQueuedAcrossSlowFlightFrames() {
    // Recorded (zero-based accepted buffer, elapsed 128-frame device quanta)
    // at 44.1 kHz. A 76 ms render left three buffers at quantum 1320. Counting
    // only starts is conservative here since the old queue rejected a block.
    let trace = [(0, 0), (94, 1075), (112, 1292), (113, 1320),
                 (114, 1320), (115, 1320), (692, 7976)]
    let frames = AudioStartup.framesPerBuffer
    let duration = Double(frames) / Double(OrbitScore.sampleRate)
    let lead = AudioStartup().webLead
    for (block, quantum) in trace {
        let currentTime = Double(quantum * 128) / 44_100
        let scheduled = lead + Double(block) * duration
        #expect(scheduled >= currentTime + 0.002)
        #expect(scheduled <= currentTime + 0.125)
    }
}

@Test func webAudioFitsCatchUpWithoutBuildingAnUnboundedQueue() {
    var startup = AudioStartup()
    _ = startup.begin(at: 0) {}
    let initial = startup.webLead
    let frames = AudioStartup.framesPerBuffer
    let duration = Double(frames) / Double(OrbitScore.sampleRate)
    let limit = AudioStartup.webStartLimit(frames: frames)
    // All three blocks of a long frame fit even on first start.
    #expect(initial + 2 * duration <= limit)
    #expect(initial + 3 * duration > limit)

    startup.submittedWebBuffer()
    // The shorter recovery delay leaves room for a fourth block if the
    // next render comes early, then the queue has to drain before a fifth.
    #expect(startup.webLead + 3 * duration <= limit)
    #expect(startup.webLead + 4 * duration > limit)
    let fade = frames + 3 * OrbitScore.framesPerTick
    let fadeLimit = AudioStartup.webStartLimit(frames: fade)
    #expect(fadeLimit < limit)
    #expect(abs(fadeLimit + Double(fade) / Double(OrbitScore.sampleRate) - 0.200) < 1e-9)

    _ = startup.stop()
    startup.submittedWebBuffer() // The previous session's fade.
    _ = startup.begin(at: 5) {}
    #expect(startup.webLead == initial)
}

@Test func audioOnlyGoesLiveAfterTheDeviceStarts() {
    var startup = AudioStartup()
    var attempts: [Double] = []
    let live = [10, 10.249, 10.25, 10.749, 10.75, 80].map { time in
        startup.begin(at: time) {
            attempts.append(time)
            if attempts.count < 3 { throw DeviceFailure.unavailable }
        }
    }
    #expect(live == [false, false, false, false, true, true])
    #expect(attempts == [10, 10.25, 10.75])
    #expect(startup.live)
}

@Test func unavailableAudioWaitsForANewSessionAfterThreeRetries() {
    var startup = AudioStartup()
    var attempts: [Double] = []
    for time in [0, 0.01, 0.25, 0.25, 0.75, 1.74, 1.75, 2, 30, 300] {
        let live = startup.begin(at: time) {
            attempts.append(time)
            throw DeviceFailure.unavailable
        }
        #expect(!live)
    }
    #expect(attempts == [0, 0.25, 0.75, 1.75])
    #expect(!startup.live)
    let stopped = startup.stop()
    let repeated = startup.stop()
    #expect(stopped && !repeated)
    let resumed = startup.begin(at: 300) {}
    #expect(resumed)
    _ = startup.stop()
    let failed = startup.begin(at: 301) { throw DeviceFailure.unavailable }
    #expect(!failed)
    _ = startup.stop()
    let retried = startup.begin(at: 301) {}
    #expect(retried)
}

@Test func anEngineThatStopsAfterStartingUsesTheSameBoundedBackoff() {
    var startup = AudioStartup()
    var starts = 0
    for time in [0.0, 0.25, 0.75, 1.75] {
        let ready = startup.begin(at: time) { starts += 1 }
        #expect(ready && startup.live)
        startup.lostDevice(at: time)
        #expect(!startup.live)
        // Late notices and catch-up ticks cannot restart a failed device.
        startup.lostDevice(at: time + 0.01)
        let early = startup.begin(at: time + 0.24) { starts += 1 }
        #expect(!early)
    }
    let exhausted = startup.begin(at: 300) { starts += 1 }
    #expect(!exhausted && starts == 4)
    // An explicit suspension ends that session. Only a fresh tick can
    // start another, even if the hardware is already available.
    let stopped = startup.stop()
    #expect(stopped && !startup.live)
    let resumed = startup.begin(at: 301) { starts += 1 }
    #expect(resumed && starts == 5)
}
