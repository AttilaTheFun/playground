import Foundation
#if os(macOS)
import CoreGraphics
import ImageIO
#endif

enum CompactPictures {
    struct Shot: Encodable, Equatable {
        let name: String
        let capture: String
    }

    // Keep the review IDs stable across the move to the package editor.
    static let screens = [
        ("01-projects", "projects", "Projects"),
        ("02-content", "project", "Content in Examples"),
        ("03-studio", "studio", "Falling Vase in 3D Studio"),
        ("04-source", "editor", "Swift source for Falling Vase"),
        ("14-terminal", "terminal", "Command input and output"),
        ("17-game", "game2048", "2048, built here and running"),
        ("18-index", "pokedex", "The Pokédex, built here and running"),
        ("20-live-trace", "live-trace", "Daybreak in Live Trace"),
        ("21-reconstruction", "reconstruction", "Chime and its waveform match"),
    ]

    private struct Group: Decodable {
        struct Entry: Decodable {
            let suggestedHumanReadableName: String
            let exportedFileName: String
        }
        let attachments: [Entry]
    }

    static func collect(results: URL, destination: URL, thumbnail: (Data) throws -> Data = picture) throws -> [Shot] {
        let manifest = try ReviewFiles.data(results, "shots/manifest.json")
        let groups = try JSONDecoder().decode([Group].self, from: manifest)
        let wanted = Set(screens.map(\.0))
        var attachments = [String: String]()
        for group in groups {
            for item in group.attachments {
                let key = String(item.suggestedHumanReadableName.prefix { $0 != "_" })
                guard wanted.contains(key) else { continue }
                let name = item.exportedFileName
                guard !name.contains("/"), !name.contains("\\"), name.hasSuffix(".png") else {
                    throw ReviewFailure("Invalid iPhone screenshot for \(key)")
                }
                guard attachments.updateValue(name, forKey: key) == nil else {
                    throw ReviewFailure("Ambiguous iPhone screenshot for \(key)")
                }
            }
        }
        var seen = [Data: String]()
        var captures = [(Shot, Data)]()
        for (key, slug, title) in screens {
            guard let name = attachments[key] else { throw ReviewFailure("Missing iPhone screenshot for \(key)") }
            guard let bytes = try? ReviewFiles.data(results, "shots/" + name) else {
                throw ReviewFailure("Invalid iPhone screenshot for \(key)")
            }
            let pixels = try thumbnail(bytes)
            guard detailed(pixels) else { throw ReviewFailure("Blank iPhone screenshot for \(key)") }
            if let other = seen.updateValue(key, forKey: pixels) {
                throw ReviewFailure("Repeated iPhone screenshot for \(key) and \(other)")
            }
            captures.append((Shot(name: title, capture: slug + ".png"), bytes))
        }
        // Finish validation before the first capture becomes visible.
        try ReviewFiles.directory(destination)
        for (shot, data) in captures {
            try data.write(to: destination.appendingPathComponent(shot.capture), options: .withoutOverwriting)
        }
        return captures.map(\.0)
    }

    /// Sample the interior of a 60 × 130 grayscale thumbnail, away from
    /// status bars and rounded corners. Keep the existing contrast threshold.
    static func detailed(_ pixels: Data) -> Bool {
        guard pixels.count == 60 * 130 else { return false }
        var low = UInt8.max, high = UInt8.min
        for y in 16..<114 {
            for x in 8..<52 {
                let value = pixels[pixels.startIndex + y * 60 + x]
                low = min(low, value)
                high = max(high, value)
            }
        }
        return high - low > 8
    }

    static func picture(_ data: Data) throws -> Data {
        #if os(macOS)
        guard data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = CGContext(data: nil, width: 60, height: 130, bitsPerComponent: 8, bytesPerRow: 60,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixels = context.data else { throw ReviewFailure("Invalid iPhone PNG") }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 60, height: 130))
        return Data(bytes: pixels, count: 60 * 130)
        #else
        throw ReviewFailure("Use a Mac with ImageIO to import iPhone pictures")
        #endif
    }
}
