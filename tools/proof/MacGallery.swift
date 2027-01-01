import Foundation
#if os(macOS)
import CoreGraphics
import ImageIO
#endif

/// The Mac review opens a 1280 × 820 point window in a fresh home.
/// The Examples row appears before the six thumbnails finish rendering.
enum MacGallery {
    // Work in quarter-scale coordinates so Retina and 1x use the same samples.
    // Each finished image has a coloured background. The temporary grey card
    // has only a small, coloured cube at its centre.
    static func ready(pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) -> Bool {
        for index in 0..<6 {
            let x = 100 + 62 * (index % 4)
            let y = 52 + 55 * (index / 4)
            var coloured = 0
            for dy in -10...10 {
                for dx in -18...18 {
                    let (r, g, b) = pixel(x + dx, y + dy)
                    if max(r, g, b) - min(r, g, b) > 10 { coloured += 1 }
                }
            }
            if coloured < 21 * 37 / 2 { return false }
        }
        return true
    }

    static func ready(capture: URL) throws -> Bool {
        #if os(macOS)
        let width = 320, height = 205
        guard let source = CGImageSourceCreateWithURL(capture as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { throw ReviewFailure("Invalid Mac projects screenshot") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return withExtendedLifetime(context) {
            let pixels = data.assumingMemoryBound(to: UInt8.self)
            return ready { x, y in
                let i = (y * width + x) * 4
                return (pixels[i], pixels[i + 1], pixels[i + 2])
            }
        }
        #else
        throw ReviewFailure("Use a Mac with ImageIO to inspect the gallery")
        #endif
    }
}
