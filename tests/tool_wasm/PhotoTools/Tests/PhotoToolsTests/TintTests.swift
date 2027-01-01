import PhotoTools
import ShakerEditor
import ShakerEditorDescription
import ShakerMedia
import Testing

@Test func aSwiftPackageToolRunsDirectlyAndThroughItsTypedRegistry() async throws {
    let image = try RGBImage(width: 2, height: 1, pixels: [255, 0, 0, 0, 0, 255])
    #expect(try Tint(amount: 0).process(input: image) == image)
    let settings = try Tint.toolSettings()
    #expect(settings == [try ToolSetting(name: "amount", kind: .number, defaultValue: "0.75", minimum: 0, maximum: 1)])
    let monochrome = try Tint().configured(with: ["amount": "1"])
    let item = ToolRegistration.tool("Fade to Gray", product: "PhotoTools", type: "Tint",
                                     input: "RGBImage", output: "RGBImage", symbol: "circle.lefthalf.filled")
    var registry = ToolRegistry()
    try registry.register(item, tool: monochrome)
    let result = try await registry.process(id: item.id, input: image, as: RGBImage.self)
    #expect(result.pixels == [54, 54, 54, 18, 18, 18])
    #expect(image.pixels == [255, 0, 0, 0, 0, 255])
    #expect(throws: ToolSetting.Failure.invalidValue) { try Tint().configured(with: ["amount": "1.01"]) }
}
