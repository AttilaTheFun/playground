import Foundation
@_spi(Office) import ShakerMedia
import Testing

@Test func officePictureStripsPrivateJPEGMarkersWithoutChangingProgressiveScans() throws {
    // Original 8×8 RGB gradient, encoded locally with Pillow at quality 73.
    // Ten scans including FF 00, an sRGB ICC_PROFILE (1 of 1) and 12-byte Adobe APP14.
    let clean = try #require(Data(base64Encoded: """
        /9j/4AAQSkZJRgABAQAAAQABAAD/4gJcSUNDX1BST0ZJTEUAAQEAAAJMbGNtcwRAAABtbnRyUkdCIFhZWiAH6wABAAEADwAfAA9\
        hY3NwQVBQTAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA9tYAAQAAAADTLWxjbXMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAtkZXNjAAABCAAAADZjcHJ0AAABQAAAAEx3dHB0AAABjAAAABRjaGFkAAABoAAAACxyWFlaA\
        AABzAAAABRiWFlaAAAB4AAAABRnWFlaAAAB9AAAABRyVFJDAAACCAAAACBnVFJDAAACCAAAACBiVFJDAAACCAAAACBjaHJtAAAC\
        KAAAACRtbHVjAAAAAAAAAAEAAAAMZW5VUwAAABoAAAAcAHMAUgBHAEIAIABiAHUAaQBsAHQALQBpAG4AAG1sdWMAAAAAAAAAAQA\
        AAAxlblVTAAAAMAAAABwATgBvACAAYwBvAHAAeQByAGkAZwBoAHQALAAgAHUAcwBlACAAZgByAGUAZQBsAHlYWVogAAAAAAAA9t\
        YAAQAAAADTLXNmMzIAAAAAAAEMQgAABd7///MlAAAHkwAA/ZD///uh///9ogAAA9wAAMBuWFlaIAAAAAAAAG+gAAA49QAAA5BYW\
        VogAAAAAAAAJJ8AAA+EAAC2w1hZWiAAAAAAAABilwAAt4cAABjZcGFyYQAAAAAAAwAAAAJmZgAA8qcAAA1ZAAAT0AAACltjaHJt\
        AAAAAAADAAAAAKPXAABUewAATM0AAJmaAAAmZgAAD1z/7gAOQWRvYmUAZAAAAAAB/9sAQwAJBgYIBgUJCAcICgkJCg0WDg0MDA0\
        aExQQFh8cISAfHB4eIycyKiMlLyUeHis7LC8zNTg4OCEqPUE8NkEyNzg1/9sAQwEJCgoNCw0ZDg4ZNSQeJDU1NTU1NTU1NTU1NT\
        U1NTU1NTU1NTU1NTU1NTU1NTU1NTU1NTU1NTU1NTU1NTU1NTU1/8IAEQgACAAIAwEiAAIRAQMRAf/EABUAAQEAAAAAAAAAAAAAA\
        AAAAAAF/8QAFQEBAQAAAAAAAAAAAAAAAAAAAAX/2gAMAwEAAhADEAAAAZYU/wD/xAAXEAADAQAAAAAAAAAAAAAAAAAAAwQR/9oA\
        CAEBAAEFApk4f//EABgRAAIDAAAAAAAAAAAAAAAAAAABAgMS/9oACAEDAQE/AaYrB//EABkRAAIDAQAAAAAAAAAAAAAAAAIDAAE\
        RIf/aAAgBAgEBPwF7jBliPMn/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/9oACAEBAAY/An//xAAYEAACAwAAAAAAAAAAAAAAAAABEQ\
        AhUf/aAAgBAQABPyES0zk//9oADAMBAAIAAwAAABAP/8QAFREBAQAAAAAAAAAAAAAAAAAAAQD/2gAIAQMBAT8QcFv/xAAYEQEBA\
        AMAAAAAAAAAAAAAAAABEQAxwf/aAAgBAgEBPxBj4U0dHP/EABYQAQEBAAAAAAAAAAAAAAAAAAEAYf/aAAgBAQABPxAMuBf/2Q==
        """))
    // A JFIF thumbnail, Exif GPS, MPF index for two pictures, APP13 and APP15.
    let headers = try #require(Data(base64Encoded: """
        /+AAE0pGSUYAAQEAAAEAAQEBDRET/+EAiEV4aWYAAE1NACoAAAAIAAGIJQAEAAAAAQAAABoAAAAAAAQAAQACAAAAAk4AAAAAAgA\
        FAAAAAwAAAFAAAwACAAAAAkUAAAAABAAFAAAAAwAAAGgAAAAAAAAAAQAAAAEAAAACAAAAAQAAAAMAAAABAAAABAAAAAEAAAAFAA\
        AAAQAAAAYAAAAB/+IAWE1QRgBNTQAqAAAACAADsAAABwAAAAQwMTAwsAEABAAAAAEAAAACsAIABwAAACAAAAAyAAAAACADAAAAA\
        AXFAAAAAAAAAAAAAAAAAAAEogAABRwAAAAA/+0AF1Bob3Rvc2hvcCAzLjAAcHJpdmF0Zf/vABBwcml2YXRlIGFwcCAxNQ==
        """))
    let comment = try #require(Data(base64Encoded: "//4AD25vdGX/2XByaXZhdGU="))
    var input = clean
    let lastScan = try #require(input.range(of: Data([0xff, 0xda]), options: .backwards))
    input.insert(contentsOf: comment, at: lastScan.lowerBound) // COM with a false EOI
    input.replaceSubrange(2..<20, with: headers)
    input.append(clean)

    // Includes the normalized zero-thumbnail JFIF and every original scan byte.
    #expect(try OfficePicture.export(input, name: "Gradient.jpg") == clean)
    try checkPictureCopies(input, expected: clean)
}

@Test func officePictureKeepsPNGColorTransparencyAndPixelsOnly() throws {
    // Two palette entries with gAMA, sRGB, PLTE, tRNS and one IDAT.
    let clean = try #require(Data(base64Encoded: """
        iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAMAAADD/I+4AAAABGdBTUEAALGPC/xhBQAAAAFzUkdCAK7OHOkAAAAGUExURQoUHtK\
        WBfgmswoAAAACdFJOUwDhoZ4f1gAAAAtJREFUeJxjYGAEAAAEAAK/ej9KAAAAAElFTkSuQmCC
        """))
    // Valid CRCs. Exif GPS, tEXt and unknown ancillary aaBC before the palette.
    let metadata = try #require(Data(base64Encoded: """
        AAAAgGVYSWZNTQAqAAAACAABiCUABAAAAAEAAAAaAAAAAAAEAAEAAgAAAAJOAAAAAAIABQAAAAMAAABQAAMAAgAAAAJFAAAAAAQ\
        ABQAAAAMAAABoAAAAAAAAAAEAAAABAAAAAgAAAAEAAAADAAAAAQAAAAQAAAABAAAABQAAAAEAAAAGAAAAAaGvU9EAAAAPdEVYdE\
        NvbW1lbnQAZXhhbXBsZfwGHSkAAAAHYWFCQ3ByaXZhdGXc5Gd6
        """))
    let text = try #require(Data(base64Encoded: "AAAAEGlUWHRub3RlAAAAAABwcml2YXRlW4yBgg=="))
    var input = clean
    input.insert(contentsOf: text, at: input.count - 12) // iTXt after the pixels
    input.insert(contentsOf: metadata, at: 33) // after IHDR
    #expect(try OfficePicture.export(input, name: "Palette.png") == clean)
    try checkPictureCopies(input, expected: clean)
}

/// A clean and an annotated image should give precisely the same exported
/// files, with the untouched original still available for project saves.
private func checkPictureCopies(_ input: Data, expected: Data) throws {
    func deck(_ data: Data) -> Deck {
        Deck(slides: [Slide(elements: [
            .init(kind: .image, x: 20, y: 20, width: 40, height: 40, image: data)
        ])])
    }
    func document(_ data: Data) -> Document {
        Document(blocks: [.image(.init(data, width: 40, height: 40))])
    }

    let original = deck(input), page = document(input)
    #expect(try original.pptx() == deck(expected).pptx())
    #expect(try page.docx() == document(expected).docx())
    #expect(try original.pdf() == deck(expected).pdf())
    #expect(try page.pdf() == document(expected).pdf())
    #expect(try original.storingPictures(in: "Resources/Slides").files.first?.bytes == input)
    #expect(try page.storingPictures(in: "Resources/Notes").files.first?.bytes == input)

    let short = Data(expected.dropLast())
    _ = try SlideElement.imageSize(short) // The dimensions alone would still pass.
    #expect(throws: (any Error).self) { try deck(short).pptx() }
    #expect(throws: (any Error).self) { try document(short).docx() }
    #expect(throws: (any Error).self) { try deck(short).pdf() }
    #expect(throws: (any Error).self) { try document(short).pdf() }
}

@Test func officePictureNamesInvalidOrTruncatedInput() {
    for data in [Data(), Data([0xff, 0xd8, 0xff]), Data([137, 80, 78, 71, 13, 10, 26, 10]), Data("invalid".utf8)] {
        do {
            _ = try OfficePicture.export(data, name: "Field study 7")
            Issue.record("Exported invalid picture data")
        } catch {
            #expect(error.localizedDescription.contains("Field study 7"))
        }
    }
}
