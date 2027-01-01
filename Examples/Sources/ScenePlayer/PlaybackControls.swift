import Foundation
import SwiftUI

public struct PlaybackControls: View {
    @Binding private var time: Float
    @Binding private var playing: Bool
    private let duration: Float
    private let speed: Float

    public init(time: Binding<Float>, playing: Binding<Bool>, duration: Float, speed: Float = 1) {
        self._time = time
        self._playing = playing
        self.duration = duration
        self.speed = speed
    }

    public var body: some View {
        HStack {
            Button(playing ? "Pause" : time >= duration ? "Replay" : "Play") {
                if time >= duration { time = 0 }
                playing.toggle()
            }
            .buttonStyle(.borderedProminent)
            Slider(value: $time, in: 0...duration) {
                Text("Playback position")
            } onEditingChanged: { editing in
                if editing { playing = false }
            }
            .labelsHidden()
            Text(String(format: "%.2f s", time)).monospacedDigit()
            Button("Reset") {
                playing = false
                time = 0
            }
        }
        .task(id: playing) {
            var last = ProcessInfo.processInfo.systemUptime
            while playing {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                let now = ProcessInfo.processInfo.systemUptime
                time = min(duration, time + Float(now - last) * speed)
                if time >= duration { playing = false }
                last = now
            }
        }
    }
}
