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
