import Foundation
import ShakerWorld
import Testing

private struct PackedWire: Codable {
    var count: Int
    var bytes: Data
    var extras: [FlightInput]
}

@Test func packedAxesKeepTheirExactBitsAndOnlyMotionCarriesToTheNextSample() throws {
    let extra = FlightInput(tool: .anchor, encore: true, tune: .init(property: .spin, value: 0.25, planet: .tide),
                            boost: 3.125, airImpulse: -5.25, countermelody: false, overtones: 1, listen: false)
    var first = extra
    first.move = [1, -0.0]
    first.turn = -0.5
    first.jump = true
    first.action = true
    first.reset = true
    let held = FlightInput(move: first.move, turn: first.turn)
    let inputs = [Timed(first, at: 0), Timed(held, at: 1), Timed(FlightInput(), at: 130)]
    let data = try JSONEncoder().encode(PackedControls(inputs))
    let wire = try JSONDecoder().decode(PackedWire.self, from: data)
    #expect(wire.count == 3 && wire.extras == [extra])
    let expected: [UInt8] = [
        127, 0, 0, 128, 63, 0, 0, 0, 128, 0, 0, 0, 191,
        0,
        135, 128, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    ]
    #expect(wire.bytes == Data(expected))
    let unpacked = try JSONDecoder().decode(PackedControls.self, from: data).events(ticks: 131)
    #expect(unpacked == inputs)
    #expect(unpacked.map { $0.value.move.y.bitPattern } == [0x80000000, 0x80000000, 0])
}

@Test func packedControlsSpanAnEmptyTakeAndTheLongestLegalPause() throws {
    let empty = try PackedControls([])
    #expect(try empty.events(ticks: 0).isEmpty)
    #expect(throws: RecordingError.incompatible) { try empty.events(ticks: 1) }
    let tiny = FlightInput(move: [.leastNonzeroMagnitude, -1], turn: .leastNormalMagnitude)
    let inputs = [Timed(FlightInput(), at: 0), Timed(tiny, at: FlightArchive.tickLimit - 1)]
    let packed = try PackedControls(inputs)
    #expect(try packed.events(ticks: FlightArchive.tickLimit) == inputs)
    for ticks in [-1, 0, 1, FlightArchive.tickLimit - 1, FlightArchive.tickLimit + 1, Int.max] {
        #expect(throws: RecordingError.incompatible) { try packed.events(ticks: ticks) }
    }
}

@Test func fiveMinutesOfAnalogMotionAndGravityEditsFitTheContinueBudget() throws {
    var inputs = [Timed<FlightInput, Int>]()
    for tick in 0..<(5 * 60 * Flight.tickRate) {
        let phase = Float(tick) / 64
        let move = SIMD2<Float>(sin(phase), cos(phase)) * 0.7
        let jump = tick % 480 == 3
        let input = FlightInput(move: move, turn: sin(phase * 0.43) * 0.23,
                                jump: jump, action: tick % 365 < 55, reset: tick == 12_000,
                                tool: tick.isMultiple(of: 1_279) ? .repel : nil, boost: jump ? 1.25 : nil)
        inputs.append(Timed(input, at: tick))
    }
    let flight = try Recording(initial: Flight(), duration: inputs.count, controls: inputs)
    let data = try FlightArchive(flight).data(preferring: FlightLink.fileLimit)
    #expect(data.count < 650_000)
    let decoded = try FlightLink.file(data)
    let matches = decoded.recording == flight
    #expect(matches)
    #expect(throws: FlightLink.Failure.linkSize) { try FlightLink.fragment(flight, start: 0) }
    #expect(throws: FlightLink.Failure.linkSize) { try FlightLink.shareURL(flight, playhead: flight.duration) }
}

@Test func packingRejectsInvalidTimesAndUnsanitizedInputs() {
    let start = Timed(FlightInput(), at: 0)
    for time in [Int.min, -1, 1, Int.max] {
        #expect(throws: RecordingError.incompatible) { try PackedControls([Timed(FlightInput(), at: time)]) }
    }
    for time in [Int.min, 0, FlightArchive.tickLimit, Int.max] {
        #expect(throws: RecordingError.incompatible) { try PackedControls([start, Timed(FlightInput(), at: time)]) }
    }
    for bad in [FlightInput(move: [0, .nan]), FlightInput(turn: 1.01), FlightInput(boost: .infinity),
                FlightInput(tune: .init(property: .orbitRadius, value: 2, planet: .eclipse))] {
        #expect(throws: RecordingError.incompatible) { try PackedControls([Timed(bad, at: 0)]) }
    }
}

@Test func malformedPackedControlsFailBeforeAnyInputCanBePlayed() {
    func reject(_ count: Int, _ bytes: [UInt8], extras: [FlightInput] = [], ticks: Int = 100) {
        #expect(throws: RecordingError.incompatible) {
            let wire = PackedWire(count: count, bytes: Data(bytes), extras: extras)
            let data = try JSONEncoder().encode(wire)
            return try JSONDecoder().decode(PackedControls.self, from: data).events(ticks: ticks)
        }
    }
    reject(Int.min, [])
    reject(Int.max, [])
    reject(2, [0])
    reject(1, [0, 0])
    reject(1, [1, 0, 0, 128]) // Truncated x.
    reject(1, [1, 0, 0, 0, 0]) // No change.
    reject(1, [2, 0, 0, 0, 64]) // y = 2.
    reject(1, [4, 0, 0, 192, 127]) // NaN turn.
    reject(1, [128, 1]) // Cannot skip tick zero.
    reject(2, [0, 128, 0])
    reject(2, [0, 128, 99]) // Event at the exclusive end.
    reject(2, [0, 128, 128])
    reject(2, [0, 128, 129, 0]) // Overlong skip.
    reject(2, [0, 128, 128, 128, 128, 1])
    reject(1, [64])
    reject(1, [0], extras: [FlightInput(listen: false)])
    reject(1, [64], extras: [FlightInput(listen: true), FlightInput(airImpulse: 1)])
    for bad in [FlightInput(), FlightInput(jump: true, boost: 1), FlightInput(move: [0.5, 0], tool: .anchor),
                FlightInput(turn: 1, listen: true), FlightInput(airImpulse: 13), FlightInput(overtones: 0)] {
        reject(1, [64], extras: [bad])
    }
}
