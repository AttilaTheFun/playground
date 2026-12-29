import ShakerGeometry
import ShakerMaterials
import ShakerOffline
import ShakerRendering
import ShakerScene
import Testing

/// Only the white wall is in view. A luminous red panel to its right is
/// outside the frustum. The optional screen sits between panel and wall.
private func studio(screen: Float? = nil) throws -> Frame {
    let dark = try EnvironmentMap { _ in .zero }
    return try Frame(
        Scene(
            "Emitters", camera: Camera(eye: [0, 0, 4], target: .zero, verticalFOV: 0.02),
            environment: dark
        ) {
            Node("wall", geometry: .box(size: [5, 5, 0.1]), material: Material("White", [0.8, 0.8, 0.8]))
            Node(
                "glow", geometry: .box(size: [0.8, 0.8, 0.01]),
                material: Material("Red", .zero, emission: [8, 0, 0])
            ).positioned([1, 0, 1.5])
            if let screen {
                Node(
                    "screen", geometry: .box(size: [0.02, 4, 4]),
                    material: Material("Screen", .zero, opacity: screen)
                ).positioned([0.25, 0, 1])
            }
        })
}

@Test func meshesIlluminateAndTransparentShadowLayersTransmit() async throws {
    let settings = RenderOptions(width: 1, height: 1, samples: 512, bounces: 0, pathTrace: true)
    let open = try await Renderer(studio(), options: settings).render()
    let closed = try await Renderer(studio(screen: 1), options: settings).render()
    let partial = try await Renderer(studio(screen: 0.5), options: settings).render()
    let clear = try await Renderer(studio(screen: 0), options: settings).render()
    #expect(open.rgb[0] > 80)
    #expect(open.rgb[1] == 0 && open.rgb[2] == 0)
    #expect(closed.rgb == [0, 0, 0])
    #expect(partial.rgb[0] > 0 && partial.rgb[0] < open.rgb[0])
    #expect(clear == open)
}

@Test func samplingAnEmitterTwoWaysDoesNotDoubleItsEnergy() async throws {
    let frame = try studio()
    var settings = RenderOptions(width: 1, height: 1, samples: 4096, bounces: 0, pathTrace: true)
    let direct = try await Renderer(frame, options: settings).render()
    settings.bounces = 1
    let combined = try await Renderer(frame, options: settings).render()
    #expect(abs(Int(direct.rgb[0]) - Int(combined.rgb[0])) < 9)
}

@Test func pathTracingDeterminismAndMirrorResponse() async throws {
    let white = try EnvironmentMap { _ in .one }
    let frame = try Frame(
        Scene(
            "Mirror", camera: Camera(eye: [0, 0, 4], target: .zero, verticalFOV: 0.2),
            environment: white
        ) {
            Node(
                "reflector", geometry: .box(size: [5, 5, 0.1]),
                material: Material("Mirror", .one, metallic: 1, roughness: 0.02))
        })
    var settings = RenderOptions(width: 7, height: 11, samples: 8, bounces: 2, workers: 1, pathTrace: true)
    let one = try await Renderer(frame, options: settings).render()
    settings.workers = 3
    let many = try await Renderer(frame, options: settings).render()
    #expect(one == many)
    #expect(one.rgb.allSatisfy { (226...236).contains($0) })
}

private actor CompletedTiles {
    private(set) var values: [Int] = []
    func record(_ value: Int) { values.append(value) }
}

@Test func percentIncreasesAndCancellationStopsPublication() async throws {
    let renderer = try Renderer(
        studio(),
        options: RenderOptions(
            width: 8, height: 102, samples: 1, bounces: 1,
            workers: 3, pathTrace: true))
    let percents = CompletedTiles()
    _ = try await renderer.render { value in await percents.record(value) }
    let values = await percents.values
    #expect(values == Array(Set(values)).sorted())
    #expect(values.count <= 100)
    #expect(values.last == 100)
    let cancelled = CompletedTiles()
    let task = Task {
        try await renderer.render { value in
            await cancelled.record(value)
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
    do {
        _ = try await task.value
        Issue.record("A cancelled render completed")
    } catch is CancellationError {}
    let stopped = await cancelled.values
    #expect(stopped.count == 1)
}
