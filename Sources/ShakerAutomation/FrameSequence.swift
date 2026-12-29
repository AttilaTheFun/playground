import ShakerDocument
import ShakerOffline
import ShakerRendering
import ShakerScene

/// A frame number always means the same clip time, including across chunks.
/// The end of the clip is exclusive so a loop never repeats its first frame.
public struct FrameSequence: Sendable {
    public let document: Document
    public let options: RenderOptions
    public let frames: Range<Int>
    public let fps: Float

    public init(
        _ document: Document, fps: Float = 30, first: Int = 0, count: Int? = nil,
        options: RenderOptions = RenderOptions()
    ) throws {
        guard let clip = document.animation, (1...240).contains(fps) else {
            throw SceneError.invalidField("animation")
        }
        try document.validate()
        let length = (fps * clip.duration).rounded(.up)
        guard length <= 1_000_000 else { throw SceneError.budgetExceeded }
        let total = Int(length)
        guard first >= 0, first < total else { throw SceneError.invalidField("first") }
        let n = count ?? (total - first)
        guard n > 0, n <= total - first else { throw SceneError.invalidField("frames") }
        self.frames = first..<(first + n)
        self.fps = fps
        self.document = document
        self.options = options
    }

    public func frame(_ index: Int, cache: inout MeshCache) throws -> Frame {
        guard frames.contains(index) else { throw SceneError.invalidField("frame") }
        return try Frame(document.pose(at: Float(index) / fps), cache: &cache)
    }

    /// Retain tessellation only, so memory use does not grow with the clip.
    /// Returning an error from the consumer stops before the next frame.
    public func render(_ consume: @Sendable (Int, Image) throws -> Void) async throws {
        var cache = MeshCache()
        for i in frames {
            try Task.checkCancellation()
            let renderer = try Renderer(frame(i, cache: &cache), options: options)
            let image = try await renderer.render()
            try consume(i, image)
        }
    }
}
