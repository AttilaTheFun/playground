import Foundation
import Physics
import ScenePlayer
import ShakerScene
import SwiftUI

@main
struct FallingVaseApp: App {
    var body: some SwiftUI.Scene {
        WindowGroup { VaseView() }
    }
}

struct VaseView: View {
    @State private var time: Float = 0
    @State private var playing = false
    @State private var impulse: Float = 1.25
    @State private var simulation = Fall()

    var body: some View {
        GeometryReader { bounds in
            let width = bounds.size.width
            let height = max(1, min(width, bounds.size.height - 108))
            VStack(spacing: 12) {
                SceneCanvas { [time, impulse] in
                    try simulation.scene(at: time, impulse: impulse)
                }
                .frame(width: width, height: height)
                HStack {
                    Text("Push")
                    Slider(value: $impulse, in: 0.3...1.6, step: 0.05) {
                        Text("Impulse")
                    } onEditingChanged: { editing in
                        if editing { playing = false }
                    }
                    .labelsHidden()
                    Text(String(format: "%.2f N·s", impulse)).monospacedDigit()
                }
                PlaybackControls(time: $time, playing: $playing, duration: 2, speed: 0.32)
                Text("Change the push and press Play, or drag the timeline to inspect the impact.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: width, height: bounds.size.height)
        }
        .padding()
    }
}

#Preview { VaseView() }
