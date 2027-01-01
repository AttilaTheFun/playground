import Foundation
import Synchronization

/// Reuse the two most recent unmasked traces between preview, further
/// operations, Freeze and Flatten. RGBImage and VectorImage are immutable
/// snapshots here, so editing the input or result never changes a cache key.
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
private enum TraceCache {
    struct Entry: Sendable {
        let image: RGBImage
        let settings: TraceSettings
        let drawing: VectorImage
    }

    static let recent = Mutex<[Entry]>([])
}

/// Settings shared by Live Trace, the image recipe and headless callers.
public struct TraceSettings: Codable, Equatable, Sendable {
    /// Pixels darker than this value become ink when colors is one.
    public var threshold: Double
    /// Zero follows the pixel grid exactly. Higher values simplify the outline
    /// and round the staircase between corners using quadratic Bézier curves.
    public var smoothing: Double
    /// One draws black ink on transparent paper. Two through sixteen fit an
    /// adaptive palette and retain the background as part of the illustration.
    public var colors: Int
    /// Merge smaller islands into the surrounding color before tracing.
    public var minimumArea: Int

    public init(threshold: Double = 0.5, smoothing: Double = 0.5, colors: Int = 1, minimumArea: Int = 4) {
        self.threshold = threshold
        self.smoothing = smoothing
        self.colors = colors
        self.minimumArea = minimumArea
    }

    func check() throws {
        guard (0...1).contains(threshold), (0...1).contains(smoothing),
              (1...16).contains(colors), (0...65_536).contains(minimumArea)
        else { throw TraceFailure.settings }
    }

    /// A matching 8-bit alpha plane can mark cutouts. Samples below 128
    /// are transparent and never contribute to the palette.
    public func trace(
        _ image: RGBImage, alpha: [UInt8]? = nil, progress: (Double) -> Void = { _ in }
    ) throws -> VectorImage {
        try check()
        try Task.checkCancellation()
        guard alpha == nil || alpha?.count == image.width * image.height else { throw MediaFailure.invalidImage }
        progress(0)
        if alpha == nil, #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *),
           let drawing = TraceCache.recent.withLock({ entries in
               entries.last { $0.settings == self && $0.image == image }?.drawing
           }) {
            progress(1)
            try Task.checkCancellation()
            return drawing
        }
        let map = try TracePalette(image: image, alpha: alpha, settings: self)
        progress(0.3)
        var tracer = TraceContours(width: image.width, height: image.height, labels: map.labels)
        if minimumArea > 1 { try tracer.mergeSmallRegions(minimumArea, preserveCutouts: alpha != nil) }
        progress(0.5)
        let paths = try tracer.paths(palette: map.fills, smoothing: smoothing, progress: progress)
        try Task.checkCancellation()
        let drawing = VectorImage(width: image.width, height: image.height, paths: paths)
        if alpha == nil { try rememberTrace(drawing, for: image) }
        else { try drawing.validate() }
        progress(1)
        try Task.checkCancellation()
        return drawing
    }

    /// For the built-in background worker. Never seed this with a model
    /// supplied by a project or by a third-party tool.
    @_spi(ShakerAnalysis)
    public func rememberTrace(_ drawing: VectorImage, for image: RGBImage) throws {
        try Task.checkCancellation()
        guard drawing.width == image.width, drawing.height == image.height else { throw TraceFailure.vector }
        try drawing.validate()
        guard #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) else { return }
        TraceCache.recent.withLock { entries in
            entries.removeAll { $0.settings == self && $0.image == image }
            if entries.count == 2 { entries.removeFirst() }
            entries.append(.init(image: image, settings: self, drawing: drawing))
        }
    }

    public static func clearTraceCache() {
        if #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) {
            TraceCache.recent.withLock { $0.removeAll() }
        }
    }
}

public enum TraceFailure: LocalizedError, Equatable {
    case settings, detail, vector, name, scale

    public var errorDescription: String? {
        switch self {
        case .settings: "Use threshold and smoothing between 0 and 1, 1–16 colors and a minimum area of 0–65,536 pixels."
        case .detail: "Too many edges to trace. Increase the minimum area, choose fewer colors or crop the image."
        case .vector: "Check the fill color, coordinates and closed contours in this vector drawing."
        case .name: "Start the name with A–Z. Use up to 64 letters (A–Z, a–z) and numbers."
        case .scale: "Choose a scale between 0.001 and 1,000 millimeters per pixel."
        }
    }
}

/// Absolute coordinates in source pixels, from the upper left. Each move
/// begins a closed contour. The two first values in quad are the control point.
public enum VectorCommand: Codable, Equatable, Sendable {
    case move(Double, Double)
    case line(Double, Double)
    case quad(Double, Double, Double, Double)
    case close
}

/// A region with one or more contours. Use the even-odd fill rule for holes.
public struct VectorPath: Codable, Equatable, Sendable {
    public var fill: UInt32
    public var commands: [VectorCommand]

    public init(fill: UInt32, commands: [VectorCommand]) {
        self.fill = fill
        self.commands = commands
    }
}

public struct VectorImage: Codable, Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var paths: [VectorPath]

    public init(width: Int, height: Int, paths: [VectorPath]) {
        self.width = width
        self.height = height
        self.paths = paths
    }

    public static let pathLimit = 2_048
    public static let commandLimit = 16_384

    /// Validate author-edited data before allocating geometry or emitting a file.
    public func validate() throws {
        try RGBImage.check(width, height)
        guard paths.count <= Self.pathLimit else { throw TraceFailure.detail }
        func check(_ x: Double, _ y: Double) throws {
            guard (0...Double(width)).contains(x), (0...Double(height)).contains(y)
            else { throw TraceFailure.vector }
        }

        var remaining = Self.commandLimit
        for path in paths {
            guard path.commands.count <= remaining else { throw TraceFailure.detail }
            remaining -= path.commands.count
            guard path.fill <= 0xFFFFFF, !path.commands.isEmpty else { throw TraceFailure.vector }
            var points = 0
            for command in path.commands {
                switch command {
                case .move(let x, let y):
                    guard points == 0 else { throw TraceFailure.vector }
                    try check(x, y)
                    points = 1
                case .line(let x, let y):
                    guard points > 0 else { throw TraceFailure.vector }
                    try check(x, y)
                    points += 1
                case .quad(let cx, let cy, let x, let y):
                    guard points > 0 else { throw TraceFailure.vector }
                    try check(cx, cy)
                    try check(x, y)
                    points += 1
                case .close:
                    guard points >= 3 else { throw TraceFailure.vector }
                    points = 0
                }
            }
            guard points == 0 else { throw TraceFailure.vector }
        }
    }
}
