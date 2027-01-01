import ScenePlayer
import ShakerRendering
import ShakerScene
import SwiftUI

@main
struct LivingRoomApp: App {
    var body: some SwiftUI.Scene {
        WindowGroup { RoomView() }
    }
}

struct RoomView: View {
    private static let room = LivingRoom.scene()
    @State private var origin = RoomView.room.camera
    @State private var camera = RoomView.room.camera
    @State private var zoom: Float = 1

    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { proxy in
                SceneCanvas { [camera, zoom] in
                    var scene = Self.room
                    scene.camera = camera.dolly(1 / zoom)
                    return scene
                }
                .contentShape(Rectangle())
                .gesture(DragGesture().onChanged { value in
                    let height = max(1, proxy.size.height)
                    camera = origin.orbit([
                        Float(value.translation.width / height),
                        Float(value.translation.height / height),
                    ])
                }.onEnded { _ in origin = camera })
            }
            HStack {
                Text("Sunday afternoon").font(.headline)
                Spacer()
                Button("Reset") {
                    camera = Self.room.camera
                    origin = camera
                    zoom = 1
                }
            }
            HStack {
                Text("Zoom")
                Slider(value: $zoom, in: 0.75...3)
            }
            Text("Drag to orbit the room.").font(.caption).foregroundStyle(.secondary)
        }
        .padding()
    }
}

#Preview { RoomView() }
