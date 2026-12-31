/// A declarative value. A simulated root creates its initial state once.
public protocol Entity {
    associatedtype Body
    var body: Body { get }
}

/// Input and rules belong to each simulation. Each step consumes exactly one tick.
public protocol Simulation: Codable, Equatable, Sendable {
    associatedtype Input: Codable, Equatable, Sendable
    /// A constant rate from 1 through 10,000 ticks per second.
    static var tickRate: Int { get }
    mutating func step(_ input: Input)
}

public struct Timed<Value, Time> {
    public var value: Value
    public var time: Time

    public init(_ value: Value, at time: Time) {
        self.value = value
        self.time = time
    }
}

extension Timed: Equatable where Value: Equatable, Time: Equatable {}
extension Timed: Codable where Value: Codable, Time: Codable {}
extension Timed: Sendable where Value: Sendable, Time: Sendable {}

/// Map an independent presentation clock to simulation ticks. A second
/// camera reading the same timestamp contributes no extra time.
public struct SimulationClock: Sendable {
    public enum Mode: Sendable { case manual, live }
    fileprivate static let rates = 1...10_000
    public let mode: Mode
    private var last: Double?
    private var remainder = 0.0
    public init(_ mode: Mode = .live) { self.mode = mode }

    public mutating func resynchronize() {
        last = nil
        remainder = 0
    }

    mutating func ticks(at instant: Double, rate: Int) -> Int {
        guard mode == .live, instant.isFinite else { return 0 }
        guard let time = last else { last = instant; return 0 }
        guard instant > time else { return 0 }
        // Subtraction can lose one unit in the last place of a large clock.
        // Account for that precision at both the tick and 100 ms boundaries.
        // Clipping only the longer half of a steady 10 Hz cadence loses time.
        let scale = Double(rate)
        let precision = max(instant.ulp, time.ulp) * scale
        let tolerance = precision < 0.5 ? max(1e-8, precision) : 1e-8
        let elapsed = (instant - time) * scale
        let limit = scale / 10
        remainder += elapsed >= limit - tolerance ? limit : elapsed
        last = instant
        let count = Int(remainder + tolerance)
        remainder -= Double(count)
        return count
    }
}

/// A take keeps only input transitions, plus periodic seek points in memory.
/// Export contains the start, controls and duration. It has no GPU handles.
public struct Recording<State: Simulation>: Codable, Equatable, Sendable {
    public let initial: State
    public fileprivate(set) var controls: [Timed<State.Input, Int>]
    public fileprivate(set) var duration: Int
    public let rate: Int

    public init(initial: State) {
        self.init(initial: initial, rate: State.tickRate)
    }

    fileprivate init(initial: State, rate: Int) {
        self.initial = initial
        controls = []
        duration = 0
        self.rate = rate
    }

    public init(initial: State, duration: Int, controls: [Timed<State.Input, Int>]) throws {
        self.init(initial: initial)
        self.duration = duration
        self.controls = controls
        try validate()
    }

    /// Keep the original wire keys and validate before exposing input(at:).
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        rate = try values.decode(Int.self, forKey: .rate)
        duration = try values.decode(Int.self, forKey: .duration)
        initial = try values.decode(State.self, forKey: .initial)
        controls = try values.decode([Timed<State.Input, Int>].self, forKey: .controls)
        try validate()
    }

    /// The control at n advances the world from tick n to tick n+1.
    public func input(at tick: Int) -> State.Input? {
        guard tick >= 0, tick < duration, controls.first?.time == 0 else { return nil }
        return controls[index(at: tick)].value
    }

    fileprivate func index(at tick: Int) -> Int {
        var lo = 0
        var hi = controls.count
        while lo + 1 < hi {
            let mid = lo + (hi - lo) / 2
            if controls[mid].time <= tick { lo = mid } else { hi = mid }
        }
        return lo
    }

    fileprivate func validate() throws {
        guard SimulationClock.rates.contains(rate), rate == State.tickRate, duration >= 0,
              duration == 0 ? controls.isEmpty : controls.first?.time == 0 else {
            throw RecordingError.incompatible
        }
        var previous = -1
        for input in controls {
            guard input.time > previous && input.time < duration else { throw RecordingError.incompatible }
            previous = input.time
        }
    }
}

public enum RecordingError: Error { case incompatible }

/// Own a timeline independently of any renderer, view lifetime or display rate.
/// Drive a world on one executor. Pass its value snapshot to other executors.
public final class World<Root: Entity> where Root.Body: Simulation {
    public typealias State = Root.Body
    public typealias Input = State.Input
    public private(set) var state: State
    public private(set) var tick = 0
    public private(set) var recording: Recording<State>
    private var checkpoints: [Timed<State, Int>] = []
    private var clock: SimulationClock
    private var clockRevision: UInt = 0

    public init(clock: SimulationClock = .init(), _ root: () -> Root) {
        let rate = State.tickRate
        precondition(SimulationClock.rates.contains(rate), "Simulation.tickRate must be in 1...10,000")
        state = root().body
        recording = Recording(initial: state, rate: rate)
        self.clock = clock
    }

    /// Discard pending presentation time. The next timestamp starts a new interval.
    public func resynchronize() {
        clock.resynchronize()
        clockRevision &+= 1
    }

    /// Sample once per simulation tick. A callback that seeks, restores or
    /// resynchronizes ends this batch before old time can advance the new state.
    @discardableResult
    public func advance(at instant: Double, didAdvance: (State) -> Void = { _ in }, input: () -> Input) -> Int {
        let count = clock.ticks(at: instant, rate: recording.rate)
        let revision = clockRevision
        for index in 0..<count {
            let sample = input()
            guard revision == clockRevision else { return index }
            advance(sample)
            didAdvance(state)
            guard revision == clockRevision else { return index + 1 }
        }
        return count
    }

    /// Start a take at the current tick and return the full previous take.
    /// The world stays at this instant, even if the next frame is paused.
    @discardableResult
    public func branch() -> Recording<State> {
        let previous = recording
        trimFuture()
        resynchronize()
        return previous
    }

    private func trimFuture() {
        if tick < recording.duration {
            recording.controls.removeAll { $0.time >= tick }
            checkpoints.removeAll { $0.time > tick }
            recording.duration = tick
        }
    }

    /// Recording a new control after seeking also branches at the current tick.
    public func advance(_ input: Input) {
        trimFuture()
        if recording.controls.last?.value != input {
            recording.controls.append(Timed(input, at: tick))
        }
        state.step(input)
        tick += 1
        recording.duration = tick
        if tick.isMultiple(of: 2 * recording.rate) { checkpoints.append(Timed(state, at: tick)) }
    }

    public func restore(_ snapshot: State) {
        state = snapshot
        recording = Recording(initial: snapshot, rate: recording.rate)
        checkpoints.removeAll()
        tick = 0
        resynchronize()
    }

    public func load(_ take: Recording<State>) throws {
        try take.validate()
        restore(take.initial)
        recording = take
    }

    public func seek(to target: Int) {
        let end = min(recording.duration, max(target, 0))
        let anchor = checkpoints.last { $0.time <= end }
        if tick > end || tick < (anchor?.time ?? 0) {
            tick = anchor?.time ?? 0
            state = anchor?.value ?? recording.initial
        }
        resynchronize()
        guard end > tick else { return }
        let controls = recording.controls
        var lo = recording.index(at: tick)
        while tick < end {
            if lo + 1 < controls.count && controls[lo + 1].time == tick { lo += 1 }
            state.step(controls[lo].value)
            tick += 1
            if tick.isMultiple(of: 2 * recording.rate), tick > (checkpoints.last?.time ?? 0) {
                checkpoints.append(Timed(state, at: tick))
            }
        }
    }
}
