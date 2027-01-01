import Foundation
import ScenePlayer
import SwiftUI

@main
struct PocketWatchApp: App {
    var body: some Scene {
        WindowGroup { WatchView() }
    }
}

struct WatchView: View {
    private static let watch = PocketWatch.scene()
    private static let film = PocketWatch.film()
    @State private var time: Float = 0
    @State private var playing = true
    @State private var follow = true

    var body: some View {
        GeometryReader { bounds in
            let height = max(1, bounds.size.height - 96)
            let aspect = max(0.35, Float(bounds.size.width / height))
            VStack(spacing: 12) {
                SceneCanvas { [time, follow] in
                    var scene = try Self.film.pose(Self.watch, at: time)
                    if !follow { scene.camera = Self.watch.camera }
                    // Keep the dial inside the shorter dimension without
                    // changing the camera path or the film’s close-ups.
                    if aspect < 1 {
                        scene.camera.verticalFOV = 2 * atan(tan(scene.camera.verticalFOV / 2) / aspect)
                    }
                    return scene
                }
                .frame(width: bounds.size.width, height: height)
                HStack {
                    Text("Meridian").font(.headline)
                    Spacer()
                    Toggle("Follow camera", isOn: $follow).frame(width: 208)
                }
                PlaybackControls(time: $time, playing: $playing, duration: Self.film.duration)
            }
        }
        .padding()
    }
}

#Preview { WatchView() }
