import Foundation

extension PDFWriter {
    /// Dimensions have already been checked by Deck.validate(). JPEG bytes
    /// and opaque PNG scanlines can be used directly by standard PDF filters.
    mutating func image(_ data: Data, remainingBytes: inout Int) throws -> Int {
        let (width, height) = try SlideElement.imageSize(data)
        let header = "/Type /XObject /Subtype /Image /Width \(width) /Height \(height) /BitsPerComponent 8"
        let bytes = Array(data)
        if bytes[0] == 0xFF {
            let color = try jpegColorSpace(bytes)
            return try stream("\(header) /ColorSpace /\(color) /Filter /DCTDecode", data)
        }
        var png = PDFPNG(bytes: bytes, width: width, height: height)
        try png.read()
        let row = 1 + (width * png.channels * png.depth + 7) / 8
        let length = row * height
        // Bound total decompression as well as the largest single image.
        guard length <= min(remainingBytes, 64 * 1024 * 1024) else { throw PDFError.limit }
        remainingBytes -= length
        guard let pixels = try? OfficeDeflate.inflateZlib(Data(png.compressed), limit: length),
              pixels.count == length,
              stride(from: 0, to: length, by: row).allSatisfy({ pixels[$0] <= 4 })
        else { throw PDFError.invalidImage }
        if (png.format == 0 || png.format == 2) && png.transparency.isEmpty && png.depth == 8 {
            let color = png.format == 0 ? "DeviceGray" : "DeviceRGB"
            let params = "/Predictor 15 /Columns \(width) /Colors \(png.channels) /BitsPerComponent 8"
            return try stream("\(header) /ColorSpace /\(color) /Filter /FlateDecode /DecodeParms << \(params) >>",
                              Data(png.compressed))
        }
        let (rgb, alpha) = try png.split(Array(pixels), row: row)
        var entries = "\(header) /ColorSpace /DeviceRGB"
        if alpha.contains(where: { $0 != 255 }) {
            let mask = try stream("\(header) /ColorSpace /DeviceGray", Data(alpha))
            entries += " /SMask \(mask) 0 R"
        }
        return try stream(entries, Data(rgb))
    }

    private func jpegColorSpace(_ bytes: [UInt8]) throws -> String {
        var p = 2, components = 0
        while p + 4 <= bytes.count && bytes[p] == 255 {
            let marker = bytes[p + 1]
            if marker == 255 { p += 1; continue }
            let length = Int(bytes[p + 2]) * 256 + Int(bytes[p + 3])
            guard length >= 2, length <= bytes.count - p - 2 else { break }
            if (0xC0...0xC2).contains(marker) {
                guard components == 0, length >= 8 else { break }
                components = Int(bytes[p + 9])
                guard bytes[p + 4] == 8, components == 1 || components == 3 else {
                    throw PDFError.unsupportedJPEG
                }
                guard length == 8 + 3 * components else { break }
            } else if marker == 0xDA {
                guard components > 0, length >= 8, p + length + 4 < bytes.count,
                      bytes.suffix(2).elementsEqual([0xFF, 0xD9]) else { break }
                return components == 1 ? "DeviceGray" : "DeviceRGB"
            }
            p += 2 + length
        }
        throw PDFError.invalidImage
    }
}

private struct PDFPNG {
    let bytes: [UInt8]
    let width: Int
    let height: Int
    var depth = 0, format = 0, channels = 0
    var palette = [UInt8](), transparency = [UInt8]()
    var compressed = [UInt8]()
    private static let table: [UInt32] = (0..<256).map {
        var c = UInt32($0)
        for _ in 0..<8 { c = (c >> 1) ^ (c & 1 == 0 ? 0 : 0xedb8_8320) }
        return c
    }

    static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        var crc = UInt32.max
        for byte in bytes { crc = table[Int((crc ^ UInt32(byte)) & 255)] ^ (crc >> 8) }
        return ~crc
    }

    private func word(_ index: Int) -> UInt32 {
        bytes[index..<(index + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    mutating func read() throws {
        var p = 8
        var seenData = false, endedData = false
        for _ in 0..<4096 {
            guard bytes.count - p >= 12, let size = Int(exactly: word(p)), size <= bytes.count - p - 12
            else { throw PDFError.invalidImage }
            let start = p + 8, end = start + size
            let type = bytes[(p + 4)..<start]
            guard type.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }),
                  bytes[p + 6] & 32 == 0,
                  Self.checksum(bytes[(p + 4)..<end]) == word(end) else { throw PDFError.invalidImage }
            let name = String(decoding: type, as: UTF8.self)
            guard name == "IHDR" || depth != 0 else { throw PDFError.invalidImage }
            if seenData && name != "IDAT" { endedData = true }
            switch name {
            case "IHDR":
                guard p == 8, size == 13 else { throw PDFError.invalidImage }
                depth = Int(bytes[start + 8])
                format = Int(bytes[start + 9])
                guard depth == 8 || ((format == 0 || format == 3) && [1, 2, 4].contains(depth)),
                      bytes[start + 10] == 0, bytes[start + 11] == 0,
                      bytes[start + 12] == 0 else { throw PDFError.unsupportedPNG }
                switch format {
                case 0, 3: channels = 1
                case 2: channels = 3
                case 4: channels = 2
                case 6: channels = 4
                default: throw PDFError.invalidImage
                }
            case "PLTE":
                guard !seenData, palette.isEmpty, transparency.isEmpty, format != 0, format != 4,
                      size >= 3, size <= 768, size % 3 == 0 else { throw PDFError.invalidImage }
                palette = Array(bytes[start..<end])
            case "tRNS":
                guard !seenData, transparency.isEmpty else { throw PDFError.invalidImage }
                switch format {
                case 0, 2:
                    guard size == channels * 2,
                          stride(from: start, to: end, by: 2).allSatisfy({ bytes[$0] == 0 })
                    else { throw PDFError.invalidImage }
                case 3:
                    guard size > 0, size <= palette.count / 3 else { throw PDFError.invalidImage }
                default: throw PDFError.invalidImage
                }
                transparency = Array(bytes[start..<end])
            case "IDAT":
                guard !endedData, format != 3 || !palette.isEmpty else { throw PDFError.invalidImage }
                seenData = true
                compressed.append(contentsOf: bytes[start..<end])
            case "IEND":
                guard seenData, size == 0, end + 4 == bytes.count else { throw PDFError.invalidImage }
                return
            case "acTL", "fcTL", "fdAT": throw PDFError.unsupportedPNG
            default:
                // Unknown ancillary chunks may contain metadata. Never inflate
                // or apply any of their contents to the pixel stream.
                guard bytes[p + 4] & 32 != 0 else { throw PDFError.unsupportedPNG }
            }
            p = end + 4
        }
        throw PDFError.limit
    }

    // Reverse PNG filters before separating the soft mask. Packed grayscale
    // and palette samples are most-significant bit first, padded per row.
    func split(_ pixels: [UInt8], row: Int) throws -> ([UInt8], [UInt8]) {
        var raw = pixels
        var rgb = [UInt8](), alpha = [UInt8]()
        rgb.reserveCapacity(3 * width * height)
        alpha.reserveCapacity(width * height)
        for y in 0..<height {
            let filter = raw[y * row]
            let first = y * row + 1
            guard filter <= 4 else { throw PDFError.invalidImage }
            if filter != 0 {
                for i in first..<(first + row - 1) {
                    let left = i >= first + channels ? raw[i - channels] : 0
                    let top = y > 0 ? raw[i - row] : 0
                    switch filter {
                    case 1: raw[i] &+= left
                    case 2: raw[i] &+= top
                    case 3: raw[i] &+= UInt8((Int(left) + Int(top)) / 2)
                    default:
                        let diagonal = y > 0 && i >= first + channels ? raw[i - row - channels] : 0
                        let a = Int(left) - Int(diagonal), b = Int(top) - Int(diagonal)
                        let c = abs(a + b)
                        let paeth = abs(b) <= min(abs(a), c) ? left : abs(a) <= c ? top : diagonal
                        raw[i] &+= paeth
                    }
                }
            }
            for x in 0..<width {
                let i = first + (x * channels * depth) / 8
                let shift = 8 - depth - (x * depth) % 8
                let sample = (raw[i] >> shift) & UInt8((1 << depth) - 1)
                let r: UInt8, g: UInt8, b: UInt8, opacity: UInt8
                switch format {
                case 0, 4:
                    r = UInt8(Int(sample) * 255 / ((1 << depth) - 1))
                    g = r
                    b = r
                    opacity = format == 4 ? raw[i + 1] : transparency.last == sample ? 0 : 255
                case 3:
                    let index = Int(sample)
                    guard 3 * index < palette.count else { throw PDFError.invalidImage }
                    r = palette[3 * index]
                    g = palette[3 * index + 1]
                    b = palette[3 * index + 2]
                    opacity = index < transparency.count ? transparency[index] : 255
                default:
                    r = raw[i]
                    g = raw[i + 1]
                    b = raw[i + 2]
                    let clear = !transparency.isEmpty && transparency[1] == r
                        && transparency[3] == g && transparency[5] == b
                    opacity = format == 6 ? raw[i + 3] : clear ? 0 : 255
                }
                rgb.append(r)
                rgb.append(g)
                rgb.append(b)
                alpha.append(opacity)
            }
        }
        return (rgb, alpha)
    }
}
