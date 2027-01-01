import ShakerEditor
import ShakerEditorDescription
import ShakerMedia
import ShakerTools
import Testing

@Test func aRecordedAttackReportsWorkBeforeCompletion() async throws {
    var samples: [Int16] = []
    for index in 0..<4_000 {
        let envelope = 4_000 - index
        samples.append(Int16((index % 23 - 11) * envelope / 2))
    }
    let input = try PCMBuffer(sampleRate: 16_000, channels: 1, samples: samples)
    let (updates, sink) = AsyncStream<Double>.makeStream()
    let sound = try await ReconstructSound().preview(input: input) { sink.yield($0) }
    sink.finish()
    var values: [Double] = []
    for await value in updates { values.append(value) }
    #expect(values.first == 0 && values.last == 1)
    #expect(values.contains { $0 > 0 && $0 < 1 })
    #expect(values == values.sorted())
    var warm = [Double]()
    let again = try SpectralSound.reconstructing(input, detail: .balanced) { warm.append($0) }
    #expect(sound == again && warm.last == 1)
}

@Test func publicToolAndLiveRecipeUseTheSameSound() async throws {
    let input = AudioInput.tone(frequency: 440, duration: 0.08, wave: .sine)
    let pcm = try input.render([])
    let tool = try ReconstructSound().configured(with: ["level": "0"])
    #expect(tool.detail == .compact)
    var registry = ToolRegistry()
    try registry.register(.reconstructSound, tool: tool)
    let sound: SpectralSound = try await registry.process(id: ToolRegistration.reconstructSound.id, input: pcm)
    let direct = try await tool.process(input: pcm)
    let live = try AudioRecipe(source: input).reconstructing(.compact, at: 0)
    #expect(sound == direct)
    #expect(try live.flatten().source == .synthesized(direct))
    #expect(try sound.render() == live.render())
    #expect(throws: ToolSetting.Failure.self) { try tool.configured(with: ["level": "3"]) }
}
