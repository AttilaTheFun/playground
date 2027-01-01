import Foundation

/// Pixel labels occupy a grid with one transparent cell around all four edges.
/// Color zero is reserved for the background and is omitted from the output.
struct TracePalette {
    let labels: [UInt8]
    let fills: [UInt32]

    init(image: RGBImage, alpha: [UInt8]?, settings: TraceSettings) throws {
        let width = image.width, height = image.height, stride = width + 2
        var grid = [UInt8](repeating: 0, count: (height + 2) * stride)
        let pixels = image.pixels
        if settings.colors == 1 {
            let cut = Int((settings.threshold * 2_550_000).rounded())
            for y in 0..<height {
                try Task.checkCancellation()
                for x in 0..<width {
                    let i = y * width + x
                    if let alpha, alpha[i] < 128 { continue }
                    let j = i * 3
                    let luma = 2126 * Int(pixels[j]) + 7152 * Int(pixels[j + 1]) + 722 * Int(pixels[j + 2])
                    if luma < cut { grid[(y + 1) * stride + x + 1] = 1 }
                }
            }
            fills = [0]
        } else {
            // Preserve diagrams and flat-color art exactly, including colors
            // which would otherwise land in the same histogram bin.
            var exact: [UInt32: UInt8] = [:]
            var palette = [UInt32]()
            loop: for y in 0..<height {
                try Task.checkCancellation()
                for x in 0..<width {
                    let i = y * width + x
                    if let alpha, alpha[i] < 128 { continue }
                    let color = Color(pixels, at: i * 3).rgb
                    if exact[color] == nil {
                        palette.append(color)
                        if palette.count > settings.colors { break loop }
                        exact[color] = UInt8(palette.count)
                    }
                    grid[(y + 1) * stride + x + 1] = exact[color] ?? 0
                }
            }
            if palette.count > settings.colors {
                var histogram = [Bin](repeating: Bin(), count: 32_768)
                for i in 0..<(width * height) {
                    if i % 4096 == 0 { try Task.checkCancellation() }
                    if let alpha, alpha[i] < 128 { continue }
                    let c = Color(pixels, at: 3 * i)
                    histogram[c.bin].add(c, count: 1)
                }
                let table = try Self.fit(histogram, limit: settings.colors)
                palette = table.palette.map(\.rgb)
                for y in 0..<height {
                    try Task.checkCancellation()
                    for x in 0..<width {
                        let i = y * width + x
                        if let alpha, alpha[i] < 128 { continue }
                        grid[(y + 1) * stride + x + 1] = table.labels[Color(pixels, at: i * 3).bin]
                    }
                }
            }
            fills = palette
        }
        labels = grid
    }

    private struct Color {
        let r: Int, g: Int, b: Int
        var rgb: UInt32 { UInt32(r << 16 | g << 8 | b) }
        var bin: Int { (r >> 3) << 10 | (g >> 3) << 5 | (b >> 3) }

        init(r: Int, g: Int, b: Int) { self.r = r; self.g = g; self.b = b }

        init(_ pixels: [UInt8], at index: Int) {
            self.init(r: Int(pixels[index]), g: Int(pixels[index + 1]), b: Int(pixels[index + 2]))
        }

        func distance(to other: Self) -> Int {
            let dr = r - other.r, dg = g - other.g, db = b - other.b
            return 2 * dr * dr + 4 * dg * dg + db * db
        }
    }

    private struct Bin {
        var r = 0, g = 0, b = 0, count = 0

        mutating func add(_ color: Color, count: Int) {
            r += count * color.r
            g += count * color.g
            b += count * color.b
            self.count += count
        }

        var color: Color {
            Color(r: (r + count / 2) / count, g: (g + count / 2) / count, b: (b + count / 2) / count)
        }
    }

    /// Initialize at the most frequent bin. Add each next swatch where it
    /// removes the greatest weighted error. Refine on the bounded histogram
    /// so a large photograph and a small illustration share the same cost cap.
    private static func fit(_ bins: [Bin], limit: Int) throws -> (palette: [Color], labels: [UInt8]) {
        let used = bins.indices.filter { bins[$0].count != 0 }
        guard let first = used.max(by: { bins[$0].count < bins[$1].count }) else { throw TraceFailure.vector }
        var centers = [bins[first].color]
        var errors = [Int](repeating: .max, count: bins.count)
        while centers.count < limit, let current = centers.last {
            try Task.checkCancellation()
            var worst = 0, score: Int64 = 0
            for i in used {
                errors[i] = min(errors[i], current.distance(to: bins[i].color))
                let weighted = Int64(errors[i]) * Int64(bins[i].count)
                if weighted > score { worst = i; score = weighted }
            }
            guard score > 0 else { break }
            centers.append(bins[worst].color)
        }

        var indices = [UInt8](repeating: 0, count: bins.count)
        for _ in 0..<6 {
            try Task.checkCancellation()
            var sums = [Bin](repeating: Bin(), count: centers.count)
            for i in used {
                let color = bins[i].color
                var best = 0, error = Int.max
                for j in centers.indices {
                    let distance = color.distance(to: centers[j])
                    if distance < error { best = j; error = distance }
                }
                indices[i] = UInt8(best + 1)
                sums[best].add(color, count: bins[i].count)
            }
            let previous = centers
            for i in centers.indices where sums[i].count != 0 { centers[i] = sums[i].color }
            if centers.elementsEqual(previous, by: { $0.rgb == $1.rgb }) { break }
        }
        return (centers, indices)
    }
}
