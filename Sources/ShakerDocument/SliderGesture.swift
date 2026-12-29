/// SwiftUI can deliver a final binding write *after* editing ends.
/// Only a new drag advances the undo group. Pass the resulting group
/// through to asynchronous builders as a value when scheduling a build.
public struct SliderGesture: Sendable {
    private var number: UInt64 = 0

    public init() {}

    public mutating func editingChanged(_ editing: Bool) {
        if editing { number &+= 1 }
    }

    public func group(_ field: String) -> String {
        field + "/" + String(number)
    }
}

/// The system color panel streams values but has no public editing callbacks.
/// A short idle interval separates consecutive changes to the same well.
public struct ColorEdits: Sendable {
    private var previous: ContinuousClock.Instant?
    private var gesture = SliderGesture()

    public init() {}

    public mutating func group(_ field: String, at now: ContinuousClock.Instant) -> String {
        if let previous, previous.duration(to: now) > .milliseconds(600) {
            gesture.editingChanged(true)
        }
        previous = now
        return gesture.group("color/" + field)
    }
}
