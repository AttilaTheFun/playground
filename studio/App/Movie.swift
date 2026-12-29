#if os(iOS) || os(macOS)
@preconcurrency import AVFoundation
import CoreVideo
import Foundation
import Metal
import ShakerMetal
import ShakerOffline

private enum MovieError: Error, CustomStringConvertible {
    case encoder, duration, frame
    var description: String {
        switch self {
        case .encoder: "This device could not encode H.264 video."
        case .duration: "Choose a clip of 60 seconds or less."
        case .frame: "The movie frame could not be rendered."
        }
    }
}

/// An independent transport keeps seeking, selection and simulation state
/// out of the live document. Render at exact frame times, never wall time.
@MainActor
private final class MovieFrames {
    let renderer: MetalViewport
    let queue: any MTLCommandQueue
    let texture: any MTLTexture

    init?(_ device: any MTLDevice, width: Int, height: Int) {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = .renderTarget
        guard let texture = device.makeTexture(descriptor: desc),
              let queue = device.makeCommandQueue(),
              let renderer = try? MetalViewport(device: device, format: desc.pixelFormat) else { return nil }
        self.texture = texture
        self.queue = queue
        self.renderer = renderer
    }

    func draw(_ movie: Session) async throws {
        try renderer.update(movie.frame, selection: nil)
        guard let command = queue.makeCommandBuffer() else { throw MovieError.frame }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].storeAction = .store
        try renderer.encode(camera: movie.camera, target: texture, pass: pass, command: command)
        let success = await withCheckedContinuation { continuation in
            command.addCompletedHandler { result in continuation.resume(returning: result.status == .completed) }
            command.commit()
        }
        guard success else { throw MovieError.frame }
    }
}

extension Session {
    func movie(width: Int, height: Int) async throws -> Data {
        guard duration > 0, duration <= 60 else { throw MovieError.duration }
        let fps: Int32 = 30
        let count = Int(ceil(duration * Float(fps)))
        let movie = try Session()
        try movie.replace(snapshot())
        movie.followingCamera = followingCamera
        movie.camera = camera
        let gpu = usesHardware ? MTLCreateSystemDefaultDevice().flatMap {
            MovieFrames($0, width: width, height: height)
        } : nil

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
            ])
        guard writer.canAdd(input) else { throw MovieError.encoder }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? MovieError.encoder }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw MovieError.encoder }
        for i in 0..<count {
            try Task.checkCancellation()
            movie.seek(Float(i) / Float(fps))
            guard movie.failure.isEmpty else { throw MovieError.frame }
            var rgb: [UInt8]?
            if let gpu {
                try await gpu.draw(movie)
            } else {
                let options = RenderOptions(width: width, height: height, samples: 1, bounces: 0, workers: 4)
                let renderer = try Renderer(movie.frame, options: options)
                rgb = try await renderer.render(camera: movie.camera).rgb
            }
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? MovieError.encoder }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            try autoreleasepool {
                var buffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                      let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess
                else { throw MovieError.encoder }
                let row = CVPixelBufferGetBytesPerRow(buffer)
                guard let base = CVPixelBufferGetBaseAddress(buffer) else {
                    CVPixelBufferUnlockBaseAddress(buffer, [])
                    throw MovieError.encoder
                }
                if let gpu {
                    gpu.texture.getBytes(base, bytesPerRow: row, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
                } else if let rgb {
                    for y in 0..<height {
                        let p = base.advanced(by: y * row).assumingMemoryBound(to: UInt8.self)
                        for x in 0..<width {
                            let k = (y * width + x) * 3
                            p[4*x] = rgb[k+2]
                            p[4*x+1] = rgb[k+1]
                            p[4*x+2] = rgb[k]
                            p[4*x+3] = 255
                        }
                    }
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: fps))
                else { throw writer.error ?? MovieError.encoder }
            }
            exportPercent = (i + 1) * 100 / count
            status = "Rendering MP4 · \(i + 1) of \(count)"
            await Task.yield()
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(count), timescale: fps))
        await withCheckedContinuation { done in writer.finishWriting { done.resume() } }
        guard writer.status == .completed else { throw writer.error ?? MovieError.encoder }
        return try Data(contentsOf: url)
    }
}
#endif
