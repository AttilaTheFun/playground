#if canImport(ShakerWorkspace) && canImport(ShakerMedia) && canImport(ShakerOffline)
import Foundation
import ShakerGeometry
import ShakerMedia
import ShakerOffline
import ShakerRendering
import ShakerWorkspace

/// A projection of known data only. Neither a Swift factory nor a registered
/// guest is evaluated for a thumbnail. Scope and cancellation follow the card.
enum ContentProjection: Sendable {
    case picture(Data)
    case sound(peaks: [Double], seconds: Double)

    fileprivate var cost: Int {
        switch self {
        case .picture(let data): data.count
        case .sound(let values, _): values.count * MemoryLayout<Double>.stride
        }
    }

    static func render(_ document: ProjectContent.Document, content: ProjectContent,
                       folder: SwiftPackageFolder) async throws -> Self? {
        try Task.checkCancellation()
        if let recipe = content.media(document.primary) {
            let resolved = try recipe.resourcePaths.isEmpty ? recipe : ProjectMedia(recipe, in: folder).document
            switch resolved {
            case .deck, .document, .spreadsheet: return nil // Cards draw their previews directly.
            case .audio(let audio):
                let output = try audio.render()
                try Task.checkCancellation()
                return .sound(peaks: output.peaks(columns: 160), seconds: output.duration)
            case .image(let image):
                return try .picture(thumbnail(of: image.render()))
            }
        }
        // An editor that only accepts a field binding need not provide an
        // automatic preview. If a second, static Studio representation was
        // registered, it can safely supply a picture for the document.
        guard let entry = document.representations.first(where: {
            if case .studio = $0.mode { return true }
            return false
        }) else { return nil }
        let model: StudioDocument?
        do { model = try content.studioWithContext(entry, in: folder) }
        catch {
            try Task.checkCancellation()
            model = content.studio(entry)
        }
        guard let model else { return nil }
        var cache = MeshCache()
        let scene = try StudioEditorScene(model.objects, cache: &cache, context: model.companion)
        let size = Point2(384, 240)
        let camera = scene.home(model.siteID, aspect: size.x / size.y)
        try Task.checkCancellation()
        return try await .picture(scene.render(camera: camera, viewport: size))
    }

    /// Downsample before handing bytes to the view. Store small images at
    /// their own size. Even a very wide or tall source has a valid short side.
    private static func thumbnail(of image: RGBImage) throws -> Data {
        let longest = max(image.width, image.height)
        let cap = min(longest, 448)
        let width = max(1, image.width * cap / longest)
        let height = max(1, image.height * cap / longest)
        var pixels = [UInt8]()
        pixels.reserveCapacity(width * height * 3)
        for y in 0..<height {
            try Task.checkCancellation()
            let row = (y * 2 + 1) * image.height / (height * 2) * image.width
            for x in 0..<width {
                let pixel = (row + (x * 2 + 1) * image.width / (width * 2)) * 3
                pixels.append(contentsOf: image.pixels[pixel..<(pixel + 3)])
            }
        }
        return ShakerOffline.Image(width: width, height: height, rgb: pixels).png()
    }
}

/// Lazy grids can ask for many cells in one turn. Keep at most two active
/// renders and 6 MiB of results per open content gallery. No global cache or
/// disk copy outlives the project window.
actor ContentProjections {
    struct Key: Hashable, Sendable {
        let project: String
        let document: String
        let revision: UUID
    }

    private var cache = [Key: ContentProjection]()
    private var recent = [Key]()
    private var cost = 0
    private var rendering = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func image(_ key: Key, document: ProjectContent.Document, content: ProjectContent,
               folder: SwiftPackageFolder) async throws -> ContentProjection? {
        try Task.checkCancellation()
        if let cached = cache[key] { return cached }
        if rendering == 2 {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            rendering += 1
        }
        defer {
            if waiting.isEmpty { rendering -= 1 }
            else { waiting.removeFirst().resume() }
        }
        try Task.checkCancellation()
        if let cached = cache[key] { return cached }
        guard let projection = try await ContentProjection.render(document, content: content, folder: folder) else {
            return nil
        }
        try Task.checkCancellation()
        if cache[key] == nil {
            recent.append(key)
            cache[key] = projection
            cost += projection.cost
            while cost > 6 * 1024 * 1024 || recent.count > 60 {
                cost -= cache.removeValue(forKey: recent.removeFirst())?.cost ?? 0
            }
        }
        return projection
    }
}
#endif
