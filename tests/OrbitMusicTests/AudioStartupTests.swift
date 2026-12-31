import Testing

private enum DeviceFailure: Error { case unavailable }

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
