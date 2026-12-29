import SwiftUI

// SwiftUI on iOS can report a complete editing session for each value in
// one continuous drag, including the settling animation after lift-off.
// Mark the first touch independently and keep the native slider gestures.
@MainActor
func inspectorSlider(
    value: Binding<Double>, in range: ClosedRange<Double>, step: Double = 0,
    onEditingChanged: @escaping (Bool) -> Void
) -> some View {
    #if os(iOS)
    Slider(value: value, in: range)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0, maximumDistance: .infinity)
            .onEnded { _ in onEditingChanged(true) })
        .accessibilityAdjustableAction { direction in
            let increment = max(step, (range.upperBound - range.lowerBound) / 20)
            let next: Double
            switch direction {
            case .increment: next = value.wrappedValue + increment
            case .decrement: next = value.wrappedValue - increment
            @unknown default: return
            }
            onEditingChanged(true)
            value.wrappedValue = min(range.upperBound, max(range.lowerBound, next))
            onEditingChanged(false)
        }
    #else
    Slider(value: value, in: range, onEditingChanged: onEditingChanged)
    #endif
}
