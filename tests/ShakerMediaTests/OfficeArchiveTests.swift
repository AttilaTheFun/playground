import Foundation
@_spi(Office) import ShakerMedia
import Testing

// A single ZIP32 member from a streaming writer. The local header carries
// no sizes or checksum. The descriptor following the payload has both.
private func streamingArchive(signature: Bool) -> Data {
    let name = Array("ppt/slides/slide1.xml".utf8)
    let compressed: [UInt8] = [51, 52, 50, 54, 49, 53, 51, 183, 176, 4, 0] // "123456789"
    let fields: [UInt8] = [20, 0, 8, 0, 8, 0, 0, 0, 33, 0]
    let sizes: [UInt8] = [0x26, 0x39, 0xf4, 0xcb, 11, 0, 0, 0, 9, 0, 0, 0]
    let lengths: [UInt8] = [UInt8(name.count), 0, 0, 0]
    var bytes: [UInt8] = [80, 75, 3, 4] + fields
    bytes += [UInt8](repeating: 0, count: 12)
    bytes += lengths + name + compressed
    if signature { bytes += [80, 75, 7, 8] }
    bytes += sizes
    let central = bytes.count
    bytes += [80, 75, 1, 2, 20, 0] + fields + sizes + lengths
    bytes += [UInt8](repeating: 0, count: 14)
    bytes += name
    let count = bytes.count - central
    bytes += [80, 75, 5, 6, 0, 0, 0, 0, 1, 0, 1, 0, UInt8(count), 0, 0, 0, UInt8(central), 0, 0, 0, 2, 0, 65, 66]
    return Data(bytes)
}

@Test func officeArchiveRoundTripsInStableOrder() throws {
    let parts = [
        "[Content_Types].xml": Data("<Types/>".utf8),
        "ppt/slides/slide1.xml": Data("<p:sld/>".utf8),
        "ppt/media/图.png": Data(0...255),
        "ppt/media/empty.bin": Data(),
    ]
    let output = try OfficeArchive.write(parts)
    #expect(try OfficeArchive.read(output) == parts)
    #expect(try OfficeArchive.write(Dictionary(uniqueKeysWithValues: parts.reversed())) == output)
    #expect(try OfficeArchive.read((Data([1]) + output).dropFirst()) == parts)
}

@Test func officeArchiveLimitsTheTotalBeforeInflatingManySmallParts() throws {
    // A zlib raw DEFLATE stream of one MiB of zeroes, with CRC32 a738ea1c.
    var payload = Data([0xed, 0xc1, 0x31, 1, 0, 0, 0, 0xc2, 0xa0, 0xf5, 0x4f, 0x6d, 8, 0x5f, 0xa0])
    payload.append(Data(repeating: 0, count: 1016))
    payload.append(contentsOf: [0x3e, 3])

    func archive(_ count: Int) throws -> Data {
        // Reuse the normal ZIP writer for offsets and names. Change both
        // headers of each three-character entry to describe deflated data.
        let parts = Dictionary(uniqueKeysWithValues: (100..<100 + count).map { (String($0), payload) })
        var zip = try OfficeArchive.write(parts)
        let stride = 30 + 3 + payload.count
        for i in 0..<count {
            let local = i * stride, central = count * stride + i * (46 + 3)
            for method in [local + 8, central + 10] {
                zip[method] = 8
                zip.replaceSubrange(method + 6..<method + 10, with: [0x1c, 0xea, 0x38, 0xa7])
                zip.replaceSubrange(method + 14..<method + 18, with: [0, 0, 16, 0])
            }
        }
        return zip
    }

    let single = try OfficeArchive.read(archive(1))
    #expect(single["100"] == Data(repeating: 0, count: 1 << 20))
    let many = try archive(65)
    #expect(many.count < 100_000)
    do {
        _ = try OfficeArchive.read(many)
        Issue.record("The 65 MiB archive exceeded the combined budget.")
    } catch {
        #expect(error.localizedDescription.contains("68,157,440 bytes"))
        #expect(error.localizedDescription.contains("64 MiB"))
    }
}

@Test(arguments: [true, false])
func officeArchiveReadsStreamingDescriptors(_ signature: Bool) throws {
    let input = streamingArchive(signature: signature)
    #expect(try OfficeArchive.read(input) == ["ppt/slides/slide1.xml": Data("123456789".utf8)])
    for offset in [6, 8, 14, 30, 54, 62, 66, 70, 74] {
        var bad = input
        bad[offset] ^= 1
        #expect(throws: (any Error).self) { try OfficeArchive.read(bad) }
    }
}

@Test func officeArchiveValidatesCRCOffsetsAndLimits() throws {
    let input = try OfficeArchive.write(["abc": Data("123456789".utf8)])
    #expect(input[14..<18].elementsEqual([0x26, 0x39, 0xf4, 0xcb]))
    let central = 42
    // Alter the payload without changing either copy of its CRC.
    var badCRC = input
    badCRC[33] ^= 1
    #expect(throws: (any Error).self) { try OfficeArchive.read(badCRC) }
    for offset in [18, 22, 26, central + 20, central + 24, central + 28, central + 42,
                   input.count - 12, input.count - 10, input.count - 6] {
        var bad = input
        bad.replaceSubrange(offset..<offset + 4, with: repeatElement(UInt8.max, count: 4))
        #expect(throws: (any Error).self) { try OfficeArchive.read(bad) }
    }
    for count in 0..<input.count {
        #expect(throws: (any Error).self) { try OfficeArchive.read(input.prefix(count)) }
    }
    var symlink = input
    symlink[central + 41] = 0xa0
    #expect(throws: (any Error).self) { try OfficeArchive.read(symlink) }
    var encrypted = input
    encrypted[6] = 1
    encrypted[central + 8] = 1
    #expect(throws: (any Error).self) { try OfficeArchive.read(encrypted) }
    var traversal = input
    for offset in [30, central + 46] {
        traversal.replaceSubrange(offset..<offset + 3, with: "../".utf8)
    }
    #expect(throws: (any Error).self) { try OfficeArchive.read(traversal) }
    let many = Dictionary(uniqueKeysWithValues: (0...4096).map { ("part\($0)", Data()) })
    #expect(throws: (any Error).self) { try OfficeArchive.write(many) }
}

@Test func officePathsStayInsideThePackage() throws {
    let source = "ppt/slides/slide1.xml"
    #expect(try OfficeArchive.resolve("../media/a%20b.png", relativeTo: source) == "ppt/media/a%20b.png")
    #expect(try OfficeArchive.resolve("/ppt/presentation.xml", relativeTo: source) == "ppt/presentation.xml")
    #expect(try OfficeArchive.resolve("./ppt/presentation.xml", relativeTo: "") == "ppt/presentation.xml")
    for path in ["", ".", "..", "a/../b", "./a", "bad//path", "a/", "/absolute", "C:/drive",
                 "a\\b", "a\0b", "%2E%2E/name", "a%2fb", "%5cserver", "a/%00b", "x#id", "a?b"] {
        #expect(throws: (any Error).self) { try OfficeArchive.write([path: Data()]) }
    }
    for target in ["../../../x", "//host/file", "https://host/foo", "file:/etc/x", "file:/../x",
                   "a/%2e%2e/b", "../", ""] {
        #expect(throws: (any Error).self) { try OfficeArchive.resolve(target, relativeTo: source) }
    }
    for names in [["a/b", "A/B"], ["a", "a/b"]] {
        #expect(throws: (any Error).self) { try OfficeArchive.write([names[0]: Data(), names[1]: Data()]) }
    }
}

@Test func officeDeflateDecodesBoundedStreams() throws {
    let plain = Data("123456789".utf8)
    let stored = Data([1, 9, 0, 246, 255]) + plain
    #expect(try OfficeDeflate.inflate(stored, limit: 9) == plain)
    let empty = Data([3, 0])
    #expect(try OfficeDeflate.inflate(empty, limit: 0).isEmpty)
    // Independent zlib vectors with fixed and dynamic Huffman tables.
    let fixed = try #require(Data(base64Encoded: "eJwzNDI2MTUzt7AEAAkeAd4="))
    let dynamic = try #require(Data(base64Encoded:
        "eJztybEJgDAQAMBV3MBeHmfICoIphGhCIri+hUPY3LUXbRllX1N9ck/1uO5pbGcrOeYvwnvvvffee++99977H/8Fo7Dc/w=="))
    let text = Data(String(repeating: "<p:sld>PowerPoint sample</p:sld>", count: 150).utf8)
    #expect(try OfficeDeflate.inflateZlib(fixed, limit: 9) == plain)
    #expect(try OfficeDeflate.inflateZlib(dynamic, limit: text.count) == text)
    #expect(try OfficeDeflate.inflate(dynamic.dropFirst(2).dropLast(4), limit: 5000) == text)
    var badAdler = dynamic
    badAdler[dynamic.count - 1] ^= 1
    #expect(throws: (any Error).self) { try OfficeDeflate.inflateZlib(badAdler, limit: 5000) }
    #expect(throws: (any Error).self) { try OfficeDeflate.inflateZlib(dynamic, limit: text.count - 1) }
    for malformed in [Data(), Data([7]), Data([5, 0, 0, 0]), Data([1, 0, 0, 0, 0]),
                      Data([3, 2, 0]), stored.dropLast(), empty + empty] {
        #expect(throws: (any Error).self) { try OfficeDeflate.inflate(malformed, limit: 30) }
    }
}
