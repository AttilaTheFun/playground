import SwiftUI
#if os(iOS)
import UIKit

// SwiftUI can report an editing begin/end pair for every single value
// during one continuous touch. Use the platform slider's touch boundary.
struct InspectorSlider: UIViewRepresentable {
    var value: Binding<Double>
    var range: ClosedRange<Double>
    var onEditingChanged: (Bool) -> Void

    init(value: Binding<Double>, in range: ClosedRange<Double>, onEditingChanged: @escaping (Bool) -> Void) {
        self.value = value
        self.range = range
        self.onEditingChanged = onEditingChanged
    }

    @MainActor final class Coordinator: NSObject {
        var control: InspectorSlider
        init(_ control: InspectorSlider) { self.control = control }

        @objc func begin() { control.onEditingChanged(true) }
        @objc func end() { control.onEditingChanged(false) }
        @objc func change(_ slider: UISlider) {
            // VoiceOver adjustments and keyboard increments have no touch.
            if !slider.isTracking { begin() }
            control.value.wrappedValue = Double(slider.value)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UISlider {
        let slider = UISlider()
        slider.addTarget(context.coordinator, action: #selector(Coordinator.begin), for: .touchDown)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.change(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.end),
                         for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return slider
    }

    func updateUIView(_ slider: UISlider, context: Context) {
        context.coordinator.control = self
        if !slider.isTracking {
            slider.minimumValue = Float(range.lowerBound)
            slider.maximumValue = Float(range.upperBound)
            slider.value = Float(value.wrappedValue)
        }
    }
}
#else
@MainActor
func InspectorSlider(value: Binding<Double>, in range: ClosedRange<Double>, onEditingChanged: @escaping (Bool) -> Void) -> some View {
    Slider(value: value, in: range, onEditingChanged: onEditingChanged)
}
#endif
