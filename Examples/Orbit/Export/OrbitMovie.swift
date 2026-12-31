#if os(macOS) || os(iOS)
import AVFoundation
import AudioToolbox
import CoreMedia
import CoreVideo
import Foundation

private struct MovieError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Use PCM frames for the common clock. Even a long take has no cumulative
/// rounding error, and an incomplete video/audio pair never advances time.
struct OrbitMovieLayout {
    static let sampleRate = 24_000
    let width, height, fps, samplesPerFrame: Int
    var rowBytes: Int { width * 4 }
    var byteCount: Int { rowBytes * height }
    private(set) var offset: Int64 = 0

    init(width: Int, height: Int, fps: Int) throws {
        guard width > 0, height > 0, width.isMultiple(of: 2), height.isMultiple(of: 2),
              width <= Int.max / 4 / height, width <= Int32.max, height <= Int32.max,
              fps > 0, Self.sampleRate.isMultiple(of: fps) else {
            throw MovieError("Use even video dimensions and a frame rate that divides 24,000.")
        }
        self.width = width
        self.height = height
        self.fps = fps
        samplesPerFrame = Self.sampleRate / fps
    }

    func validate(bgraBytes: Int, audioCount: Int) throws {
        guard bgraBytes == byteCount, audioCount == 2 * samplesPerFrame else {
            throw MovieError("A movie frame must contain \(byteCount) BGRA bytes and \(samplesPerFrame) stereo samples.")
        }
    }

    mutating func advance() { offset += Int64(samplesPerFrame) }
}

/// Only the writer's private directory is removed on failure. A move on
/// the destination volume also refuses to overwrite a file created while
/// the movie was being encoded.
private final class MovieDraft {
    let writer: AVAssetWriter
    private let directory, destination: URL
    private var discarded = false

    init(destination: URL) throws {
        let files = FileManager.default
        guard destination.isFileURL, !destination.hasDirectoryPath, !files.fileExists(atPath: destination.path) else {
            throw MovieError("Choose a new file for the movie.")
        }
        self.destination = destination
        directory = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                  appropriateFor: destination, create: true)
        do {
            writer = try AVAssetWriter(outputURL: directory.appendingPathComponent("Replay.mp4"), fileType: .mp4)
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }

    func install() throws {
        try FileManager.default.moveItem(at: writer.outputURL, to: destination)
        discard()
    }

    func discard() {
        guard !discarded else { return }
        discarded = true
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: directory)
    }

    deinit { discard() }
}

/// Encode top-row-first BGRA8 images and matching interleaved Int16 audio. The destination is published
/// only after both encoders have finished.
@MainActor final class OrbitMovie {
    private enum State { case ready, appending, finishing, complete, cancelled }
    private var state = State.ready
    private var layout: OrbitMovieLayout
    private let draft: MovieDraft
    private let video, audio: AVAssetWriterInput
    private let pixels: AVAssetWriterInputPixelBufferAdaptor
    private let format: CMAudioFormatDescription
    private var completion: CheckedContinuation<Void, Never>?

    private var writer: AVAssetWriter { draft.writer }
    private var timestamp: CMTime { CMTime(value: layout.offset, timescale: CMTimeScale(OrbitMovieLayout.sampleRate)) }

    init(url: URL, width: Int, height: Int, fps: Int = 30) throws {
        layout = try OrbitMovieLayout(width: width, height: height, fps: fps)
        let rate = OrbitMovieLayout.sampleRate
        guard let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rate),
                                      channels: 2, interleaved: true) else {
            throw MovieError("Stereo PCM is unavailable.")
        }
        format = pcm.formatDescription
        draft = try MovieDraft(destination: url)
        let writer = draft.writer
        let target = Double(width) * Double(height) * Double(fps) * 0.20
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(min(60_000_000, max(1_000_000, target))),
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: 2 * fps
            ],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 96_000
        ]
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video),
              writer.canApply(outputSettings: audioSettings, forMediaType: .audio) else {
            throw MovieError("This device cannot encode the requested H.264 and AAC movie.")
        }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        audio = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings, sourceFormatHint: format)
        video.mediaTimeScale = CMTimeScale(rate)
        pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])
        writer.movieTimeScale = CMTimeScale(rate)
        writer.shouldOptimizeForNetworkUse = true
        for track in [video, audio] {
            guard writer.canAdd(track) else { throw MovieError("The movie writer rejected a track.") }
            writer.add(track)
        }
        guard writer.startWriting() else { throw writer.error ?? MovieError("The movie writer did not start.") }
        writer.startSession(atSourceTime: .zero)
    }

    /// AVAssetWriter can ask for the next sound packet before it accepts
    /// this picture, or vice versa. Each producer advances only after its
    /// own track accepts a sample. Finish each track as soon as it runs out.
    func write(frames: Int, image: () throws -> Data, sound: () throws -> [Int16]) async throws {
        guard state == .ready else { throw MovieError("The movie is not accepting frames.") }
        state = .appending
        do {
            guard frames > 0 else { throw MovieError("The movie has no frames.") }
            var pictures = 0, packets = 0
            var deadline = ContinuousClock.now.advanced(by: .seconds(30))
            while pictures < frames || packets < frames {
                try checkWriting()
                var progressed = false
                if packets < frames && audio.isReadyForMoreMediaData {
                    let samples = try sound()
                    try layout.validate(bgraBytes: layout.byteCount, audioCount: samples.count)
                    let pts = CMTime(value: Int64(packets) * Int64(layout.samplesPerFrame),
                                     timescale: CMTimeScale(OrbitMovieLayout.sampleRate))
                    try appendAudio(samples, at: pts)
                    packets += 1
                    if packets == frames { audio.markAsFinished() }
                    progressed = true
                }
                if pictures < frames && video.isReadyForMoreMediaData {
                    let bytes = try image()
                    try layout.validate(bgraBytes: bytes.count, audioCount: layout.samplesPerFrame * 2)
                    try appendVideo(bytes)
                    layout.advance()
                    pictures += 1
                    if pictures == frames { video.markAsFinished() }
                    progressed = true
                }
                if progressed {
                    deadline = ContinuousClock.now.advanced(by: .seconds(30))
                    await Task.yield()
                } else {
                    guard ContinuousClock.now < deadline else { throw MovieError("The movie encoder stalled.") }
                    try await Task.sleep(for: .milliseconds(2))
                }
            }
            try checkWriting()
            state = .finishing
            writer.endSession(atSourceTime: timestamp)
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    guard state == .finishing, !Task.isCancelled, writer.status == .writing else {
                        continuation.resume()
                        return
                    }
                    completion = continuation
                    writer.finishWriting { [weak self] in
                        Task { @MainActor in self?.signalCompletion() }
                    }
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.cancel() }
            }
            try Task.checkCancellation()
            guard state != .cancelled else { throw CancellationError() }
            guard writer.status == .completed else { throw writer.error ?? MovieError("The movie could not finish.") }
            try draft.install()
            state = .complete
        } catch {
            cancel()
            throw error
        }
    }

    func cancel() {
        guard state != .complete, state != .cancelled else { return }
        state = .cancelled
        draft.discard()
        signalCompletion()
    }

    private func signalCompletion() {
        completion?.resume()
        completion = nil
    }

    private func checkWriting() throws {
        try Task.checkCancellation()
        guard state != .cancelled else { throw CancellationError() }
        guard writer.status == .writing else { throw writer.error ?? MovieError("The movie encoder stopped.") }
    }

    private func appendVideo(_ bgra: Data) throws {
        var buffer: CVPixelBuffer?
        guard let pool = pixels.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
            throw MovieError("Could not allocate a movie image.")
        }
        try copyRows(bgra, to: buffer)
        guard pixels.append(buffer, withPresentationTime: timestamp) else {
            throw writer.error ?? MovieError("The encoder rejected a video frame.")
        }
    }

    private func copyRows(_ data: Data, to buffer: CVPixelBuffer) throws {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
            throw MovieError("The movie image could not be locked.")
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let pitch = CVPixelBufferGetBytesPerRow(buffer)
        guard let dest = CVPixelBufferGetBaseAddress(buffer), pitch >= layout.rowBytes,
              CVPixelBufferGetWidth(buffer) == layout.width,
              CVPixelBufferGetHeight(buffer) == layout.height else {
            throw MovieError("Unexpected movie image layout.")
        }
        try data.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { throw MovieError("The movie image is empty.") }
            for y in 0..<layout.height {
                dest.advanced(by: y * pitch).copyMemory(
                    from: start.advanced(by: y * layout.rowBytes), byteCount: layout.rowBytes
                )
            }
        }
    }

    private func appendAudio(_ samples: [Int16], at time: CMTime) throws {
        let size = samples.count * MemoryLayout<Int16>.stride
        var data: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: size, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &data
        ) == noErr, let data else { throw MovieError("Could not allocate movie audio.") }
        try samples.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress,
                  CMBlockBufferReplaceDataBytes(with: start, blockBuffer: data,
                                                offsetIntoDestination: 0, dataLength: size) == noErr else {
                throw MovieError("Could not copy movie audio.")
            }
        }
        var sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: data, formatDescription: format,
            sampleCount: layout.samplesPerFrame, presentationTimeStamp: time,
            packetDescriptions: nil, sampleBufferOut: &sample
        ) == noErr, let sample else { throw MovieError("Could not time movie audio.") }
        guard audio.append(sample) else { throw writer.error ?? MovieError("The encoder rejected an audio block.") }
    }
}
#endif
