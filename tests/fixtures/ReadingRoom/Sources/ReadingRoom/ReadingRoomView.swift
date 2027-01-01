import Destruction
import Foundation
import Physics
import ShakerOffline
import ShakerRendering
import ShakerScene

/// Every position on the timeline starts with the same authored scene.
/// Scrubbing backwards doesn't accumulate impulses or round-off errors.
struct RoomPreview: Equatable, Sendable {
    var values: [String: Float] = [:]
    var tick = 0

    func scene() throws -> ShakerScene.Scene {
        var scene = try SceneInputs.evaluate(makeScene, values: values)
        // Leave room below the table to see the pieces land.
        scene.camera = Camera(eye: [1.4, 1.25, 3.6], target: [0.15, 0.5, 0.4])
        guard tick > 0 else { return scene }
        var world = try PhysicsWorld(scene, systems: [FractureSystem()])
        try world.applyImpulse([-0.35, 0, 1.2], to: "vase")
        for _ in 0..<tick {
            try Task.checkCancellation()
            try world.step()
        }
        return world.scene
    }

    @concurrent func frame() async throws -> (Frame, [Field]) {
        let room = try scene()
        return (try Frame(room), room.inputs ?? [])
    }

    @concurrent static func render(_ frame: Frame, width: Int, samples: Int) async throws -> ShakerOffline.Image {
        let options = RenderOptions(width: width, height: width * 2 / 3, samples: samples, bounces: 0)
        return try await Renderer(frame, options: options).render()
    }
}

#if canImport(SwiftUI)
import CoreGraphics
import SwiftUI

public struct ReadingRoomView: View {
    @State private var preview = RoomPreview()
    @State private var fields: [Field] = []
    @State private var picture: CGImage?
    @State private var problem: String?

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Reading Room").font(.title2.bold())
                    Spacer()
                    Button("Reset") { preview = RoomPreview() }
                }
                ZStack {
                    Color(red: 0.17, green: 0.22, blue: 0.19)
                    if let picture {
                        SwiftUI.Image(picture, scale: 1, label: Text("Armchair, lamp, table and porcelain vase"))
                            .resizable().scaledToFit()
                    } else if problem == nil {
                        ProgressView().tint(.white)
                    }
                }
                .aspectRatio(1.5, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                if let problem {
                    Text(problem).foregroundStyle(.red)
                }
                HStack {
                    Button("Push vase") { preview.tick = 135 }
                        .buttonStyle(.borderedProminent)
                    Slider(value: Binding(get: { Double(preview.tick) }, set: { preview.tick = Int($0) }),
                           in: 0...180, step: 1) { Text("Time after push") }
                        .labelsHidden()
                    Text("\(Float(preview.tick) * PhysicsWorld.timeStep, specifier: "%.2f") s")
                        .monospacedDigit()
                }
                Divider()
                ForEach(fields, id: \.id) { field in
                    let value = Binding(
                        get: { preview.values[field.id] ?? field.initialValue ?? field.value },
                        set: { preview.values[field.id] = $0 })
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(field.label)
                            Spacer()
                            Text("\(value.wrappedValue, specifier: "%g") \(field.unit)")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: value, in: field.minimum...field.maximum,
                               step: field.step > 0 ? field.step : 0.01) { Text(field.label) }
                            .labelsHidden()
                    }
                }
            }
            .padding()
            .frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
        }
        .task(id: preview) { await update(preview) }
    }

    private func update(_ state: RoomPreview) async {
        do {
            if picture != nil { try await Task.sleep(for: .milliseconds(60)) }
            let (frame, inputs) = try await state.frame()
            try Task.checkCancellation()
            fields = inputs
            problem = nil
            // Show a quick pass first, then refine while the controls are still.
            for (width, samples) in [(240, 1), (720, 2)] {
                let image = try await RoomPreview.render(frame, width: width, samples: samples)
                try Task.checkCancellation()
                guard let data = CGDataProvider(data: Data(image.rgb) as CFData),
                      let result = CGImage(width: width, height: image.height, bitsPerComponent: 8,
                                           bitsPerPixel: 24, bytesPerRow: width * 3,
                                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: [],
                                           provider: data, decode: nil, shouldInterpolate: true,
                                           intent: .defaultIntent) else {
                    problem = "The scene image couldn’t be displayed."
                    return
                }
                picture = result
            }
        } catch {
            if !Task.isCancelled { problem = String(describing: error) }
        }
    }
}
#endif
