import ShakerEditor
import ShakerEditorDescription
import ShakerMedia
import ShakerTools
import Testing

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
