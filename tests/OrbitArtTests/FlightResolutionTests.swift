import Testing

private extension FlightResolution {
    mutating func play(_ frames: Int, at hz: Double) {
        for _ in 0..<frames { observe(interval: 1 / hz, playing: true) }
    }
}

@Test func smoothPhonesAndOccasionalLateFramesKeepAllTheDetail() {
    for rate in [30, 60, 120] {
        var display = FlightResolution()
        for _ in 0..<5 {
            display.play(rate * 3, at: Double(rate))
            display.observe(interval: 0.10, playing: true)
        }
        #expect(display.scale == 1.5)
    }
}

@Test func aSlowOpeningStepsDownOnceBeforeTheFirstTransfer() {
    var display = FlightResolution()
    display.play(6, at: 16)
    #expect(display.scale == 1.5)
    display.play(1, at: 16)
    #expect(display.scale == 1.0)
    display.play(15, at: 16)
    #expect(display.scale == 1.0)
    display.play(1, at: 16)
    #expect(display.scale == 0.8)
}

@Test func oneLaunchStallDoesNotReduceDetailOrRestartTheShortWindow() {
    var display = FlightResolution()
    display.observe(interval: 0.49, playing: true)
    display.play(3, at: 30)
    #expect(display.scale == 1.5)
    display.observe(interval: 0.016, playing: false)
    display.play(7, at: 16)
    #expect(display.scale == 1.5)
    display.play(9, at: 16)
    #expect(display.scale == 1.0)
}

@Test func slowFramesReduceTheSurfaceAndOnlySustainedHeadroomRestoresIt() {
    var display = FlightResolution()
    display.play(4, at: 8)
    #expect(display.scale == 1.0)
    display.play(16 * 5, at: 16)
    #expect(display.scale == 0.625)
    display.play(8 * 8, at: 8)
    #expect(display.scale == 0.5)
    display.play(64 * 6, at: 64)
    #expect(display.scale == 0.5)
    display.play(64, at: 64)
    #expect(display.scale == 0.625)
    display.play(64 * 30, at: 64)
    #expect(display.scale == 1.5)
}

@Test func aPauseOrAHiddenTabDoesNotCountAsSlowRendering() {
    var display = FlightResolution()
    display.observe(interval: 0.49, playing: true)
    display.observe(interval: 4, playing: true)
    for _ in 0..<8 {
        display.play(3, at: 8)
        display.observe(interval: 0.125, playing: false)
        display.play(3, at: 8)
        display.observe(interval: 4, playing: true)
    }
    #expect(display.scale == 1.5)
    display.play(4, at: 8)
    display.play(64 * 6, at: 64)
    display.observe(interval: 0.016, playing: false)
    display.play(64 * 3, at: 64)
    #expect(display.scale == 1.0)
}
