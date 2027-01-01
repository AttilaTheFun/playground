import ShakerEditor
import ShakerEditorDescription
import ShakerGeometry
import ShakerMedia
import ShakerTools
import Testing

@Test func publicTraceToolAndLiveRecipeShareOneConfiguration() async throws {
    let input = ImageInput.gradient(width: 32, height: 24, first: 0x0B456A, last: 0xFEC93D)
    let rgb = try input.render([])
    let tool = try LiveTrace().configured(with: [
        "colors": "4", "smoothing": "0.25", "threshold": "0.4", "minimumArea": "2"
    ])
    #expect(tool.settings == TraceSettings(threshold: 0.4, smoothing: 0.25, colors: 4, minimumArea: 2))
    var registry = ToolRegistry()
    try registry.register(.liveTrace, tool: tool)
    let drawing: VectorImage = try await registry.process(id: ToolRegistration.liveTrace.id, input: rgb)
    #expect(Set(drawing.paths.map(\.fill)).count == 4)
    let direct = try await tool.process(input: rgb)
    let recipe = ImageRecipe(source: input, effects: [.trace(tool.settings)])
    #expect(direct == drawing)
    #expect(try recipe.vectorImage() == drawing)
    #expect(try recipe.flatten().source == .vector(drawing))
    #expect(try recipe.render() == drawing.render())
    #expect(throws: ToolSetting.Failure.self) { try tool.configured(with: ["colors": "17"]) }
    #expect(throws: ToolSetting.Failure.self) { try tool.configured(with: ["threshold": "1.01"]) }
    #expect(throws: ToolSetting.Failure.self) { try tool.configured(with: ["minimumArea": "-1"]) }
}

@Test func traceToolSupportsCancellationAndRetry() async throws {
    let image = try ImageInput.initial.render([])
    let result = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await LiveTrace().process(input: image)
    }
    await #expect(throws: CancellationError.self) { try await result.value }
    let paths = try await LiveTrace().preview(input: image)
    #expect(!paths.paths.isEmpty)
}

/// A raster four-point star becomes both a Swift drawing and a 2 mm solid.
/// This profile includes nearly straight joins that collapse at mesh precision.
@Test func traceToExtrudedBadge() async throws {
    let side = 136
    var pixels = [UInt8]()
    for y in 0..<side {
        for x in 0..<side {
            let ink = (abs(x - 68) + 4) * (abs(y - 68) + 4) < 256
            let v: UInt8 = ink ? 0 : 255
            pixels += [v, v, v]
        }
    }
    let image = try RGBImage(width: side, height: side, pixels: pixels)
    var badge = try await LiveTrace().process(input: image)
    try #require(badge.paths.count == 1)
    badge.paths[0].fill = 0x125E62
    let source = try badge.swiftFactory(named: "Spark")
    #expect(source.contains("VectorPath(fill: 0x125E62"))
    #expect(source.contains(".quad("))
    let loops = try badge.contours(millimetersPerPixel: 0.25)
    try #require(loops.count == 1)
    let profile = loops[0].map { $0 / 1_000 }
    let mesh = try Mesh.extrude(profile, depth: 0.002)
    let report = mesh.inspect()
    #expect(report.closedAndOriented)
    #expect(report.signedVolume > 0)
    #expect(report.bounds.size.z == 0.002)
}
