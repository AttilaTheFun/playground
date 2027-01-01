import ShakerEditor
import ShakerMedia

/// Blend each pixel toward its luminance. The default inspector comes
/// from the same declarations in a linked app and an isolated Wasm tool.
@Editable public nonisolated struct Tint: PortableTool, Sendable {
    @Editable(value: 0.75, range: 0...1) public var amount: Double

    public func process(input: RGBImage) throws -> RGBImage {
        guard (0...1).contains(amount) else { throw MediaFailure.invalidEffect }
        var pixels = input.pixels
        for y in 0..<input.height {
            try Task.checkCancellation()
            let start = y * input.width * 3
            for p in stride(from: start, to: start + input.width * 3, by: 3) {
                let gray = 0.2126 * Double(pixels[p]) + 0.7152 * Double(pixels[p+1]) + 0.0722 * Double(pixels[p+2])
                for c in p...p+2 {
                    let color = Double(pixels[c])
                    pixels[c] = UInt8(clamping: Int((color + (gray - color) * amount).rounded()))
                }
            }
            ToolProgress.report(Double(y + 1) / Double(input.height))
        }
        return try RGBImage(width: input.width, height: input.height, pixels: pixels)
    }
}
