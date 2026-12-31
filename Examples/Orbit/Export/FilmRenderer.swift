#if os(macOS) || os(iOS)
import Foundation
import Metal
import ShakerScene
import ShakerWorld

/// Give the movie its own world, camera and unshared render target. The
/// encoder can run faster or slower than 30 fps without dropping a tick.
@MainActor final class FilmRenderer {
    private let renderer: OrbitRenderer
    private let queue: any MTLCommandQueue
    private let target: any MTLTexture
    let width: Int
    let height: Int

    private init(width: Int, height: Int) throws {
        self.width = width
        self.height = height
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = .renderTarget
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let target = device.makeTexture(descriptor: desc) else {
            throw OrbitIssue("Couldn't allocate the movie viewport.")
        }
        self.queue = queue
        self.target = target
        renderer = try OrbitRenderer(device: device, format: .bgra8Unorm)
    }

    private func frame(_ world: Expedition, rig: TheaterRig) throws -> Data {
        let f = world.state
        let ratio = Float(width) / Float(height)
        let camera = rig.camera(f, aspect: ratio)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].storeAction = .store
        let command = try renderer.encode(texture: target, queue: queue, pass: pass, flight: f, camera: camera,
                                          time: f.localTime, input: world.recording.input(at: world.tick - 1) ?? FlightInput(), intro: 0)
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { throw OrbitIssue("Couldn't render a movie frame.") }
        var pixels = Data(count: width * height * 4)
        pixels.withUnsafeMutableBytes { (block: UnsafeMutableRawBufferPointer) in
            target.getBytes(block.baseAddress!, bytesPerRow: 4 * width,
                            from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        return pixels
    }

    static func export(_ take: Recording<Flight>, clip: ClosedRange<Int>, rig: TheaterRig, sound: Bool,
                       to url: URL, progress: @MainActor (Double) -> Void) async throws {
        guard clip.lowerBound < clip.upperBound, clip.lowerBound >= 0, clip.upperBound <= take.duration,
              clip.upperBound - clip.lowerBound <= Flight.tickRate * 60 else {
            throw OrbitIssue("Select a clip between one tick and a minute.")
        }
        let stage = try FilmRenderer(width: 1280, height: 720)
        func timeline() throws -> Expedition {
            let world = World(clock: .init(.manual)) { SolarSystem() }
            try world.load(take)
            world.seek(to: clip.lowerBound)
            return world
        }
        let scene = try timeline()
        let music = try timeline()
        let movie = try OrbitMovie(url: url, width: stage.width, height: stage.height)
        var score = OrbitScore()
        if music.tick > 0 { score.reset(to: music.state) }
        let count = (clip.upperBound - clip.lowerBound + 3) / 4
        var pcm = [Int16]()
        do {
            try await movie.write(frames: count) {
                let pixels = try autoreleasepool { try stage.frame(scene, rig: rig) }
                scene.seek(to: min(clip.upperBound, scene.tick + 4))
                progress(Double(scene.tick - clip.lowerBound) / Double(clip.upperBound - clip.lowerBound))
                return pixels
            } sound: {
                pcm.removeAll(keepingCapacity: true)
                for _ in 0..<4 {
                    if music.tick >= clip.upperBound || !sound {
                        pcm.append(contentsOf: repeatElement(Int16(0), count: OrbitScore.framesPerTick * 2))
                    } else {
                        score.follow(music.state)
                        if clip.upperBound - music.tick <= 5 { score.fadeOut() }
                        score.render(frames: OrbitScore.framesPerTick, into: &pcm)
                    }
                    if music.tick < clip.upperBound { music.seek(to: music.tick + 1) }
                }
                return pcm
            }
        } catch {
            movie.cancel()
            throw error
        }
    }
}
#endif
