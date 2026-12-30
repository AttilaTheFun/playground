/// A continuous sample is independent of the clock driving it. It can
/// represent a recorded gesture, a generated signal or a playhead itself.
public protocol Animation<Value, Time>: Sendable {
    associatedtype Value
    associatedtype Time
    func value(at time: Time) -> Value
}

public struct TimeCurve<Value, Time>: Animation {
    private let sample: @Sendable (Time) -> Value

    public init(_ sample: @escaping @Sendable (Time) -> Value) {
        self.sample = sample
    }

    public func value(at time: Time) -> Value { sample(time) }
}

extension Animation {
    public func map<Output>(_ transform: @escaping @Sendable (Value) -> Output) -> TimeCurve<Output, Time> {
        TimeCurve { transform(self.value(at: $0)) }
    }

    /// Sample in a different clock, for example a local field's seconds
    /// at a world tick. Chaining this operation composes the time maps.
    public func retime<Clock>(_ localTime: @escaping @Sendable (Clock) -> Time) -> TimeCurve<Value, Clock> {
        TimeCurve { self.value(at: localTime($0)) }
    }

    public func retime<Clock: Animation>(_ clock: Clock) -> TimeCurve<Value, Clock.Time> where Clock.Value == Time {
        retime { clock.value(at: $0) }
    }
}

extension TimeCurve where Value: Sendable, Time: Comparable & Sendable {
    /// Hold the last recorded value between changes. A seek never advances
    /// a cursor shared with another viewport or the live simulation.
    public init?(recording: [Timed<Value, Time>]) {
        self.init(samples: recording) { lower, _, _ in lower.value }
    }

    private init?(
        samples: [Timed<Value, Time>],
        between: @escaping @Sendable (Timed<Value, Time>, Timed<Value, Time>, Time) -> Value
    ) {
        guard let first = samples.first, let last = samples.last, first.time <= last.time else { return nil }
        for i in samples.indices.dropFirst() where !(samples[i - 1].time < samples[i].time) { return nil }
        self.init { time in
            guard time > first.time else { return first.value }
            guard time < last.time else { return last.value }
            var low = 0, high = samples.count - 1
            while low + 1 < high {
                let mid = low + (high - low) / 2
                if samples[mid].time <= time { low = mid } else { high = mid }
            }
            if samples[low].time == time { return samples[low].value }
            return between(samples[low], samples[high], time)
        }
    }
}

extension TimeCurve where Value: Sendable, Time: BinaryFloatingPoint & Sendable {
    /// Strictly increasing keyframes. Hold at both ends and pass the
    /// normalized position between neighboring keys to the interpolator.
    public init?(
        keyframes: [Timed<Value, Time>],
        interpolate: @escaping @Sendable (Value, Value, Time) -> Value
    ) {
        guard keyframes.allSatisfy({ $0.time.isFinite }) else { return nil }
        self.init(samples: keyframes) { a, b, t in
            interpolate(a.value, b.value, Curve.position(t, from: a.time, to: b.time))
        }
    }
}

public enum Curve {
    fileprivate static func position<T: BinaryFloatingPoint>(_ t: T, from start: T, to end: T) -> T {
        let span = end - start
        // Opposite finite endpoints can be farther apart than T can store.
        if span.isInfinite && start.isFinite && end.isFinite {
            let half = start / 2
            return (t / 2 - half) / (end / 2 - half)
        }
        return (t - start) / span
    }

    /// Cubic easing with zero velocity at both ends.
    public static func smooth<T: BinaryFloatingPoint>(_ t: T) -> T {
        let u = min(1, max(0, t))
        return u * u * (3 - 2 * u)
    }

    public static func smooth<T: BinaryFloatingPoint>(_ t: T, from start: T, to end: T) -> T {
        guard start != end else { return t < start ? 0 : 1 }
        return smooth(position(t, from: start, to: end))
    }
}
