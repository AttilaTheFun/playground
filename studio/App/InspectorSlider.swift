import SwiftUI

// SwiftUI on iOS can report a complete editing session for each value in
// one continuous drag, including the settling animation after lift-off.
// Mark the first touch independently and keep the native slider gestures.
@MainActor
func inspectorSlider(
    value: Binding<Double>, in range: ClosedRange<Double>, onEditingChanged: @escaping (Bool) -> Void
) -> some View {
    #if os(iOS)
    Slider(value: value, in: range)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0, maximumDistance: .infinity)
            .onEnded { _ in onEditingChanged(true) })
    #else
    Slider(value: value, in: range, onEditingChanged: onEditingChanged)
    #endif
}
