import ShakerWorld
import Testing

@Test func aWatchedFlightRecoversTheActualJumpAndOnlyOneAudioBuffer() {
    let world = Expedition(clock: .init(.live)) { SolarSystem() }
    let inputs = FlightTour.inputs
    for input in inputs.prefix(190) { world.advance(input) }
    var recovery = TourRecovery()
    var now = 1.0
    var presented = [Int]()
    world.advance(at: now) { inputs[world.tick] }
    func update(_ interval: Double) {
        now += interval
        let count = world.advance(at: now, didAdvance: { presented.append($0.tick) }) { inputs[world.tick] }
        recovery.advance(world, interval: interval, steps: count, inputs: inputs, ready: true) { input, state in
            #expect(input == inputs[state.tick - 1])
            presented.append(state.tick)
        }
    }
    update(0.118)
    #expect(world.tick == 202)
    update(0.116)
    #expect(world.tick == 218 && world.state.guided)
    update(0.350)
    #expect(world.tick == 234)
    update(0.050)
    #expect(world.tick == 240 && presented == Array(191...240))

    let reference = Expedition(clock: .init(.manual)) { SolarSystem() }
    for input in inputs.prefix(240) { reference.advance(input) }
    #expect(world.state == reference.state && world.recording == reference.recording)
}

@Test func interruptedToursDiscardTimeFromBeforeAnAudioOrClockBreak() {
    let inputs = FlightTour.countermelody
    for interruption in ["muted", "hidden", "resync", "seek"] {
        let world = Expedition(clock: .init(.live)) { SolarSystem() }
        var recovery = TourRecovery()
        var now = 0.0
        world.advance(at: now) { inputs[world.tick] }
        func update(_ interval: Double, ready: Bool = true) {
            now += interval
            let steps = world.advance(at: now) { inputs[world.tick] }
            recovery.advance(world, interval: interval, steps: steps, inputs: inputs, ready: ready) { _, _ in
                Issue.record("Unexpected tour input after \(interruption)")
            }
        }
        update(0.124)
        switch interruption {
        case "muted": update(0.16, ready: false)
        case "hidden":
            world.resynchronize()
            update(60)
            #expect(world.tick == 12)
        case "resync":
            world.resynchronize()
            update(0.14)
            #expect(world.tick == 12)
        default:
            world.seek(to: 3)
            update(0.14)
            #expect(world.tick == 3 && world.recording.duration == 12)
        }
        update(0.114)
    }
}

@Test func guidedCatchUpNeverSpillsPastTheLastInputOrDawn() {
    var recovery = TourRecovery()
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    let inputs = Array(FlightTour.inputs.prefix(15))
    for input in inputs.prefix(12) { world.advance(input) }
    recovery.advance(world, interval: 0.16, steps: 12, inputs: inputs, ready: true) { _, _ in
        Issue.record("Insufficient tour inputs for a full block")
    }
    #expect(world.tick == 12)

    var final = Flight()
    final.won = true
    final.dawn = 0.999
    world.restore(final)
    recovery.advance(world, interval: 0.16, steps: 12, inputs: inputs, ready: true) { _, _ in }
    #expect(world.state.dawn == 1 && world.tick == 1)
}

@Test func onlyAnEstablishedWebTourUsesTheShorterRecoveryLead() {
    var startup = AudioStartup()
    _ = startup.begin(at: 0) {}
    #expect(startup.leadForWeb(tour: true) == 0.088 && !startup.webReady)
    startup.submittedWebBuffer()
    let duration = Double(TourRecovery.ticks) / Double(Flight.tickRate)
    #expect(startup.leadForWeb(tour: true) + 5 * duration <= 0.200)
    #expect(startup.leadForWeb(tour: false) == 0.060)
    startup.submittedWebBuffer(accepted: false)
    #expect(!startup.webReady && startup.leadForWeb(tour: true) == 0.060)
    _ = startup.stop()
    #expect(!startup.webReady && startup.leadForWeb(tour: true) == 0.088)
}

@Test func aMultiBlockTourStartLeavesRoomForTheNextSlowFrame() {
    var startup = AudioStartup()
    _ = startup.begin(at: 0) {}
    let frames = AudioStartup.framesPerBuffer
    let block = Double(frames) / Double(OrbitScore.sampleRate)
    let normal = startup.leadForWeb(tour: true, interval: (2 * block).nextDown)
    let two = startup.leadForWeb(tour: true, interval: 2 * block)
    #expect(normal == 0.088 && two == 0.060)
    #expect(two + 2 * block >= normal + block)

    // sky-a0 supplied three buffers together, then three more 84.745 ms
    // later. At the original lead the sixth would end 203.255 ms ahead.
    let first = startup.leadForWeb(tour: true, interval: 0.195820)
    let limit = AudioStartup.webStartLimit(frames: frames)
    #expect(normal + 5 * block - 0.084745 > limit)
    #expect(first + 5 * block - 0.084745 <= limit)
    #expect(startup.leadForWeb(tour: false, interval: 0.195820) == normal)
    #expect(startup.leadForWeb(tour: true, interval: 0.5) == normal)
    startup.submittedWebBuffer(accepted: false)
    #expect(!startup.webReady && startup.leadForWeb(tour: true, interval: 0.016) == normal)
    startup.submittedWebBuffer()
    #expect(startup.leadForWeb(tour: true, interval: 0.195820) == 0.020)
}
