import Foundation
import ShakerMedia
import Testing

private func little<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
    withUnsafeBytes(of: value.littleEndian) { Array($0) }
}

// Build independent synthetic RIFF fixtures, including odd-sized chunks.
private func wave(_ bits: UInt16, tag: UInt16 = 1, channels: UInt16 = 1,
                  valid: UInt16? = nil, mask: UInt32 = 0, metadata: Bool = false,
                  samples: [UInt8]) -> Data {
    func chunk(_ name: String, _ payload: [UInt8]) -> [UInt8] {
        Array(name.utf8) + little(UInt32(payload.count)) + payload + (payload.count.isMultiple(of: 2) ? [] : [0])
    }
    let width = channels * (bits / 8)
    let rate: UInt32 = 48_000
    var format = little(valid == nil ? tag : 0xfffe) + little(channels)
    format += little(rate) + little(rate * UInt32(width)) + little(width) + little(bits)
    if let valid {
        format += [22, 0] + little(valid) + little(mask) + little(UInt32(tag))
        format += [0, 0, 16, 0, 128, 0, 0, 170, 0, 56, 155, 113]
    } else if tag == 3 {
        format += [0, 0]
    }
    var body = Array("WAVE".utf8) + chunk("fmt ", format)
    if metadata { body += chunk("JUNK", [7, 13, 21]) }
    body += chunk("data", samples)
    return Data(chunk("RIFF", body))
}

@Test func integerWAVDecodesWholeFramesAtEachWidth() throws {
    let unsigned = try PCMBuffer(wav: wave(8, metadata: true, samples: [0, 127, 128, 129, 255]))
    #expect(unsigned.samples == [-32768, -256, 0, 256, 32512])
    #expect(unsigned.sampleRate == 48_000 && unsigned.frameCount == 5)
    let packed = try PCMBuffer(wav: wave(24, samples: [0, 0, 128, 255, 255, 127, 1, 0, 0]))
    #expect(packed.samples == [.min, .max, 0])
    let stereo = try PCMBuffer(wav: wave(32, channels: 2, samples: [
        0, 0, 0, 192, 255, 255, 255, 127,
        0, 0, 0, 128, 32, 28, 52, 18,
    ]))
    #expect(stereo.samples == [-16384, .max, .min, 0x1234])
    #expect(stereo.channels == 2 && stereo.frameCount == 2)
    #expect(try PCMBuffer(wav: stereo.wav()) == stereo)
}

@Test func floatWAVClipsFinitePeaksAndRefusesNonfiniteSamples() throws {
    let signal: [Float] = [-.greatestFiniteMagnitude, -1, -0.5, -0.0, 0.5, 1, .greatestFiniteMagnitude]
    let recording = wave(32, tag: 3, samples: signal.flatMap { little($0.bitPattern) })
    #expect(try PCMBuffer(wav: recording).samples == [.min, .min, -16384, 0, 16384, .max, .max])
    let precise: [Double] = [-0.25, 0.0000152587890625, 0.9999999999999999]
    let wide = wave(64, tag: 3, valid: 64, mask: 4, samples: precise.flatMap { little($0.bitPattern) })
    #expect(try PCMBuffer(wav: wide).samples == [-8192, 1, .max])
    for value in [Double.nan, Double.infinity, -Double.infinity] {
        let narrow = wave(32, tag: 3, samples: little(Float(value).bitPattern))
        let wide = wave(64, tag: 3, samples: little(value.bitPattern))
        #expect(throws: MediaFailure.invalidAudio) { try PCMBuffer(wav: narrow) }
        #expect(throws: MediaFailure.invalidAudio) { try PCMBuffer(wav: wide) }
    }
}

@Test func extensibleWAVHonorsLeftAlignedBitsAndSpeakerOrder() throws {
    let packed = wave(24, channels: 2, valid: 20, mask: 3, samples: [0xf0, 0x23, 0x81, 0, 0xff, 0x7f])
    #expect(try PCMBuffer(wav: packed).samples == [Int16(bitPattern: 0x8123), .max])
    let padded = wave(32, valid: 24, samples: [0, 1, 0, 128])
    #expect(try PCMBuffer(wav: padded).samples == [.min])
    var wrongGUID = padded
    wrongGUID[59] ^= 1
    var wrongSize = packed
    wrongSize[36] = 20
    for data in [
        wrongGUID, wrongSize,
        wave(24, valid: 20, samples: [1, 0, 0]),
        wave(32, valid: 16, samples: [0, 1, 0, 0]),
        wave(16, valid: 0, samples: [0, 0]),
        wave(16, valid: 17, samples: [0, 0]),
        wave(16, valid: 16, mask: 3, samples: [0, 0]),
        wave(32, tag: 3, valid: 24, samples: [0, 0, 0, 0]),
        wave(8, tag: 7, valid: 8, samples: [128]),
    ] {
        #expect(throws: MediaFailure.invalidAudio) { try PCMBuffer(wav: data) }
    }
}

@Test func invalidWAVLengthsAndSampleCountsFailBeforeConversion() throws {
    let mono = wave(24, samples: [0, 0, 0])
    for field in [4, 16, 24, 28, 32, 40] {
        var invalid = mono
        invalid.replaceSubrange(field..<field + 4, with: [0xff, 0xff, 0xff, 0xff])
        #expect(throws: MediaFailure.invalidAudio) { try PCMBuffer(wav: invalid) }
    }
    var truncated = mono.dropLast()
    truncated[4] -= 1
    for data in [
        truncated, wave(8, samples: []), wave(24, samples: [1, 2]),
        wave(16, channels: 2, samples: [0, 0]), wave(8, channels: 3, samples: [0, 0, 0]),
        wave(16, tag: 3, samples: [0, 0]), wave(64, samples: Array(repeating: 0, count: 8)),
    ] {
        #expect(throws: MediaFailure.invalidAudio) { try PCMBuffer(wav: data) }
    }
    let large = wave(8, samples: Array(repeating: 128, count: 1_200_001))
    #expect(throws: MediaFailure.limit) { try PCMBuffer(wav: large) }
    let oversized = Data(count: MediaDocument.resourceByteLimit + 1)
    #expect(throws: MediaFailure.limit) { try PCMBuffer(wav: oversized) }
}

@Test func integerAndFloatSourcesProduceTheSameStandaloneSynth() throws {
    // Use an exactly representable 8-bit diagnostic signal so a change in
    // sign, alignment or channel order affects the reconstructed oscillator.
    let values = (0..<6_997).map { i in
        Int8(80 * sin(2 * Double.pi * 513.27 * Double(i) / 48_000))
    }
    let recordings = [
        wave(8, metadata: true, samples: values.map { UInt8(Int($0) + 128) }),
        wave(16, samples: values.flatMap { little(Int16($0) << 8) }),
        wave(24, samples: values.flatMap { [0, 0, UInt8(bitPattern: $0)] }),
        wave(32, valid: 24, samples: values.flatMap { little(Int32($0) << 24) }),
        wave(32, tag: 3, samples: values.flatMap { little((Float($0) / 128).bitPattern) }),
        wave(64, tag: 3, valid: 64, samples: values.flatMap { little((Double($0) / 128).bitPattern) }),
    ]
    let reference = try SpectralSound(analyzing: PCMBuffer(wav: recordings[0]))
    let tone = try #require(reference.partials.first)
    #expect(abs(tone.frequency - 513.27) < 0.05)
    for file in recordings {
        let recipe = try AudioRecipe(source: AudioInput.embeddingImport(file)).resynthesized()
        #expect(recipe.source == .synthesized(reference))
        let source = try MediaDocument.audio(recipe).swiftSource()
        #expect(!source.contains("base64"))
        #expect(try MediaDocument(swiftSource: source) == .audio(recipe))
    }
}

@Test func WAVImportsRetainOriginalPrecisionAndMetadataThroughReopen() throws {
    let original = wave(24, metadata: true, samples: [7, 0, 64, 25, 0, 192])
    let path = "Resources/Signal.wav"
    let asset = try MediaAsset(.importSource(original), document: .audio(AudioRecipe(effects: [.reverse])), path: path)
    #expect(asset.bytes == original)
    guard case let .audio(saved) = try MediaDocument(swiftSource: asset.document.swiftSource(), resolving: { name in
        #expect(name == path)
        return asset.bytes
    }) else { Issue.record("Expected an audio recipe"); return }
    #expect(try saved.render().samples == [-16384, 16384])

    func embed<Input: MediaInput>(_ input: Input.Type) throws -> Input { try Input.embeddingImport(original) }
    let embedded = try embed(AudioInput.self)
    #expect(embedded == .wav(base64: original.base64EncodedString()))
    let frozen = try AudioRecipe(source: embedded, effects: [.reverse]).freeze()
    let document = MediaDocument.audio(frozen)
    #expect(try MediaDocument(swiftSource: document.swiftSource()) == document)
    #expect(try frozen.unfreeze().render() == saved.render())
}
