import Foundation
import ShakerMedia
import Testing

struct LiveTraceTests {
    private static func tile(_ width: Int, _ height: Int, _ color: (Int, Int) -> UInt32) throws -> RGBImage {
        var pixels = [UInt8]()
        for y in 0..<height {
            for x in 0..<width {
                let c = color(x, y)
                for shift in [16, 8, 0] { pixels.append(UInt8(truncatingIfNeeded: c >> shift)) }
            }
        }
        return try RGBImage(width: width, height: height, pixels: pixels)
    }

    @Test func exactGridRoundTripsEveryThreeByThreeMask() throws {
        for mask in 0..<512 {
            let input = try Self.tile(3, 3) { x, y in mask & (1 << (y * 3 + x)) == 0 ? 0xFFFFFF : 0 }
            let vector = try TraceSettings(smoothing: 0, minimumArea: 0).trace(input)
            #expect(try vector.render() == input)
        }
    }

    @Test func holesAndIslandsStaySeparate() throws {
        let ring = try Self.tile(9, 9) { x, y in
            let d = max(abs(x - 4), abs(y - 4))
            return d == 3 || d == 0 ? 0 : 0xFFFFFF
        }
        let vector = try TraceSettings(smoothing: 0, minimumArea: 0).trace(ring)
        #expect(vector.paths.count == 2)
        #expect(vector.paths.first?.commands.filter { $0 == .close }.count == 2)
        #expect(try vector.render() == ring)
        let svg = try vector.svg()
        #expect(svg.contains("fill-rule=\"evenodd\""))
        #expect(svg.contains("fill=\"#000000\""))
        #expect(!svg.contains("<image"))
        let cleaned = try TraceSettings(minimumArea: 2).trace(ring)
        #expect(cleaned.paths.count == 1)
        #expect(try cleaned.render(background: 0x12A5F0).pixels[120] == 0x12)
        let diagonal = try Self.tile(2, 2) { x, y in x == y ? 0 : 0xFFFFFF }
        #expect(try TraceSettings(minimumArea: 1).trace(diagonal).paths.count == 2)
    }

    @Test func colorFittingPreservesFlatArtworkAndAlphaCutouts() throws {
        let colors: [UInt32] = [0xFA141E, 0xFB141E, 0x2743BC]
        let image = try Self.tile(18, 8) { x, _ in colors[x / 6] }
        let setting = TraceSettings(colors: 3)
        #expect(try setting.trace(image).render() == image)
        var alpha = [UInt8](repeating: 255, count: 18 * 8)
        alpha[42] = 127
        let shape = try setting.trace(image, alpha: alpha)
        let rgb = try shape.render(background: 0x123456)
        #expect(Array(rgb.pixels[126..<129]) == [0x12, 0x34, 0x56])
        #expect(try shape.svg().contains("#FB141E"))
        #expect(throws: MediaFailure.invalidImage) { try setting.trace(image, alpha: []) }
        #expect(try TraceSettings(colors: 2, minimumArea: 0).trace(image).paths.count == 2)
    }

    @Test func workerMessagesRetainExactSettingsPathsAndCurves() throws {
        let input = try Self.tile(48, 48) { x, y in
            x * x + y * y < 1_636 ? 0x0E66F2 : 0xF18324
        }
        let settings = TraceSettings(threshold: 0.4, smoothing: 0.37, colors: 2, minimumArea: 8)
        let drawing = try settings.trace(input)
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let sent = try decoder.decode(TraceSettings.self, from: encoder.encode(settings))
        let result = try decoder.decode(VectorImage.self, from: encoder.encode(drawing))
        try result.validate()
        #expect(sent == settings)
        #expect(result == drawing)
    }

    @Test func adaptivePaletteAndSharedCurvesDoNotExposeTheBackground() throws {
        let image = try Self.tile(126, 96) { x, y in
            let dx = x - 60, dy = y - 40
            let amount = ((dx * dx + dy * dy) / 19) % 201
            return UInt32(amount << 16) + UInt32((200 - amount) << 8)
        }
        let setting = TraceSettings(smoothing: 0.65, colors: 4, minimumArea: 5)
        let vector = try setting.trace(image)
        #expect(try setting.trace(image) == vector)
        #expect(Set(vector.paths.map(\.fill)).count == 4)
        let pixels = try vector.render(background: 0x0000FF).pixels
        #expect(stride(from: 2, to: pixels.count, by: 3).allSatisfy { pixels[$0] == 0 })
    }

    @Test func smoothingProducesCurvesWithoutBendingLongStraightEdges() throws {
        let disk = try Self.tile(128, 128) { x, y in
            let a = x - 64, b = y - 64
            return a * a + b * b < 50 * 50 ? 0 : 0xFFFFFF
        }
        let raw = try TraceSettings(smoothing: 0).trace(disk)
        let smooth = try TraceSettings().trace(disk)
        #expect(try !raw.svg().contains("Q"))
        #expect(try smooth.svg().contains("Q"))
        #expect(smooth.paths[0].commands.count < raw.paths[0].commands.count)
        let sample = try smooth.render()
        let delta = zip(disk.pixels, sample.pixels).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        #expect(delta < 4 * disk.pixels.count)

        let crossing = try Self.tile(180, 110) { x, y in
            y == 50 || abs(x - y - 25) <= 1 ? 0 : 0xFFFFFF
        }
        let result = try TraceSettings().trace(crossing).render()
        #expect(result.pixels[(50 * 180 + 150) * 3] == 0)
        #expect(result.pixels[(54 * 180 + 100) * 3] == 255)
    }

    @Test func cachedTraceIsIsolatedFromSourceAndVectorEdits() throws {
        let settings = TraceSettings(smoothing: 0, minimumArea: 0)
        let black = try Self.tile(5, 5) { _, _ in 0 }
        let whiteDot = try Self.tile(5, 5) { x, y in x == 2 && y == 2 ? 0xFFFFFF : 0 }
        var drawing = try settings.trace(black)
        drawing.paths.removeAll()
        #expect(try settings.trace(black).render() == black)
        #expect(try settings.trace(whiteDot).render() == whiteDot)
        #expect(try settings.trace(black, alpha: [UInt8](repeating: 0, count: 25)).paths.isEmpty)
        #expect(try settings.trace(black).render() == black)
        #expect(try TraceSettings(threshold: 0).trace(black).paths.isEmpty)
        TraceSettings.clearTraceCache()
        #expect(try settings.trace(whiteDot).render() == whiteDot)
    }

    @Test func controlsAndCancellationAreHonored() async throws {
        let input = try Self.tile(16, 16) { x, _ in x > 7 ? 0xBBBBBB : 0x666666 }
        let low = try TraceSettings(threshold: 0.25).trace(input)
        #expect(low.paths.isEmpty)
        var values = [Double]()
        let high = try TraceSettings(threshold: 0.9).trace(input) { values.append($0) }
        #expect(high.paths.count == 1)
        #expect(values.first == 0 && values.last == 1)
        #expect(values == values.sorted())
        _ = try TraceSettings().trace(input)
        let canceled = Task {
            try TraceSettings().trace(input) { value in
                if value > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await canceled.value }
    }
}
