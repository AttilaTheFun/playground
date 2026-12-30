#if os(macOS) || os(iOS)
import AVFoundation
import AudioToolbox
import CoreMedia
import CoreVideo
import Foundation
import Testing

@Test func orbitMovieKeepsAnExactAudioClock() throws {
    for fps in [24, 25, 30, 48, 50, 60, 120] {
        var layout = try OrbitMovieLayout(width: 638, height: 360, fps: fps)
        try layout.validate(bgraBytes: 638 * 360 * 4, audioCount: 48_000 / fps)
        for _ in 0..<(fps * 3_600) { layout.advance() }
        #expect(layout.offset == 3_600 * 24_000)
    }
    #expect(throws: (any Error).self) { try OrbitMovieLayout(width: 319, height: 180, fps: 30) }
    #expect(throws: (any Error).self) { try OrbitMovieLayout(width: 320, height: 180, fps: 59) }
}

private func scratchMovie() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
}

@MainActor @Test func orbitMovieCancelsAndNeverReplacesAnExistingFile() async throws {
    let url = scratchMovie()
    defer { try? FileManager.default.removeItem(at: url) }
    let frame = Data(repeating: 0, count: 320 * 180 * 4)
    let silence = [Int16](repeating: 0, count: 1_600)
    let cancelled = try OrbitMovie(url: url, width: 320, height: 180)
    let job = Task {
        try await cancelled.write(frames: 120, image: { frame }, sound: { silence })
    }
    job.cancel()
    do {
        try await job.value
        Issue.record("A cancelled movie finished.")
    } catch is CancellationError {}
    cancelled.cancel()
    #expect(!FileManager.default.fileExists(atPath: url.path))

    let invalid = try OrbitMovie(url: url, width: 320, height: 180)
    do {
        try await invalid.write(frames: 1, image: { frame }, sound: { [0, 0] })
        Issue.record("A short audio block was accepted.")
    } catch {}
    #expect(!FileManager.default.fileExists(atPath: url.path))

    let collision = try OrbitMovie(url: url, width: 320, height: 180)
    let other = Data("unrelated".utf8)
    try other.write(to: url, options: .withoutOverwriting)
    do {
        try await collision.write(frames: 1, image: { frame }, sound: { silence })
        Issue.record("The writer replaced a file created during export.")
    } catch {}
    #expect(try Data(contentsOf: url) == other)
}

/// Encode two contrasting rows of color at an unaligned width so both
/// the row stride and vertical orientation matter to the decoded result.
@Test func orbitMovieEncodesBothTracksAndPreservesImageOrientation() async throws {
    let url = scratchMovie()
    defer { try? FileManager.default.removeItem(at: url) }
    let width = 318, height = 180
    let movie = try await OrbitMovie(url: url, width: width, height: height)
    var bgra = Data(capacity: width * height * 4)
    for y in 0..<height {
        let color: [UInt8] = y < height / 2 ? [0, 0, 255, 255] : [255, 0, 0, 255]
        for _ in 0..<width { bgra.append(contentsOf: color) }
    }
    let audio = (0..<1_600).map { i -> Int16 in
        let period = i.isMultiple(of: 2) ? 80 : 40
        return Int16(sin(Double(i / 2) * 2 * .pi / Double(period)) * 2_000)
    }
    let image = bgra
    try await movie.write(frames: 95, image: { image }, sound: { audio })
    let asset = AVURLAsset(url: url)
    let videos = try await asset.loadTracks(withMediaType: .video)
    let sounds = try await asset.loadTracks(withMediaType: .audio)
    let video = try #require(videos.first)
    let sound = try #require(sounds.first)
    let pictures = try await video.load(.formatDescriptions)
    let formats = try await sound.load(.formatDescriptions)
    let picture = try #require(pictures.first)
    let format = try #require(formats.first)
    #expect(CMFormatDescriptionGetMediaSubType(picture) == kCMVideoCodecType_H264)
    #expect(CMFormatDescriptionGetMediaSubType(format) == kAudioFormatMPEG4AAC)
    let stream = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(format))
    #expect(stream.pointee.mSampleRate == 24_000)
    #expect(stream.pointee.mChannelsPerFrame == 2)
    let duration = try await asset.load(.duration)
    #expect(abs(duration.seconds - 95.0 / 30) < 0.001)

    let reader = try AVAssetReader(asset: asset)
    let decoded = AVAssetReaderTrackOutput(track: video, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ])
    try #require(reader.canAdd(decoded))
    reader.add(decoded)
    try #require(reader.startReading())
    var count = 0
    while let frame = decoded.copyNextSampleBuffer() {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(frame)
        #expect(abs(timestamp.seconds - Double(count) / 30) < 0.001)
        if count == 0 {
            let buffer = try #require(CMSampleBufferGetImageBuffer(frame))
            try #require(CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            try #require(CVPixelBufferGetHeight(buffer) == height && CVPixelBufferGetWidth(buffer) == width)
            let base = try #require(CVPixelBufferGetBaseAddress(buffer))
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            let top = base.advanced(by: stride * 20 + 40)
            let bottom = base.advanced(by: stride * 160 + 40)
            #expect(top.load(fromByteOffset: 2, as: UInt8.self) > 200)
            #expect(bottom.load(as: UInt8.self) > 200)
        }
        count += 1
    }
    #expect(count == 95)
    #expect(reader.status == .completed)
}
#endif
