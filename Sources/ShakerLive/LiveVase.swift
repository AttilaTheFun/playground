import ShakerDocument
import ShakerGeometry
import ShakerScene

/// A request freezes the editor revision, code and inspector together.
/// A host may evaluate it in another task or send it to a compiler worker.
public struct RadiusRequest: Encodable, Equatable, Sendable {
    public let ticket: UInt64
    public let revision: UInt64
    public let source: String
    public let vase: Vase
    public let rings: Int
    public var base: Float { vase.base }
    public var neck: Float { vase.neck }
    public var bulge: Float { vase.bulge }

    public func evaluate(_ function: (Float, Float, Float, Float) throws -> Float) rethrows -> [Float] {
        try (0...rings).map { i in
            try function(Float(i) / Float(rings), base, neck, bulge)
        }
    }
}

/// A presentation override, separate from the authored parametric object.
/// A renderer can use mesh directly or render the resolved geometry.
public struct LiveShape: Sendable {
    public let path: String
    public let generation: UInt64
    public let request: RadiusRequest
    public let geometry: Geometry
    public let mesh: Mesh

    public func preview(in scene: Scene) throws -> Scene {
        var displayed = scene
        try displayed.edit(path) { node in
            guard case .vase = node.geometry else { throw SceneError.invalidNode(path) }
            node.geometry = geometry
        }
        return displayed
    }
}

public struct LiveVase: Sendable {
    public static let defaultSource = """
        public func radiusV1(_ t: Float, _ base: Float, _ neck: Float, _ bulge: Float) -> Float {
            base + (neck - base) * t + bulge * 4 * t * (1 - t)
        }
        """
    public let path: String
    public private(set) var active: LiveShape?
    public private(set) var diagnostic: String?
    private var pending: RadiusRequest?
    private var ticket: UInt64 = 0

    public init(path: String) { self.path = path }

    /// Use a new source for an explicit code edit. On a slider change pass
    /// nil to run the last successful function even if the editor has errors.
    public mutating func request(_ editor: Editor, source: String? = nil, rings: Int = 32) throws -> RadiusRequest
    {
        guard let node = editor.document.scene.node(at: path), case .vase(let vase) = node.geometry else {
            throw SceneError.invalidNode(path)
        }
        guard (2...512).contains(rings) else { throw SceneError.budgetExceeded }
        ticket &+= 1
        let request = RadiusRequest(
            ticket: ticket, revision: editor.revision,
            source: source ?? active?.request.source ?? Self.defaultSource, vase: vase, rings: rings)
        pending = request
        if source != nil { diagnostic = nil }
        return request
    }

    public mutating func reject(_ request: RadiusRequest, in editor: Editor, diagnostic: String) {
        guard request == pending, request.revision == editor.revision else { return }
        pending = nil
        self.diagnostic = diagnostic
    }

    /// Never replace a valid generation with an outdated or partial mesh.
    @discardableResult
    public mutating func publish(_ request: RadiusRequest, samples: [Float], in editor: Editor) throws -> Bool {
        guard request == pending, request.revision == editor.revision,
            let node = editor.document.scene.node(at: path), node.geometry == .vase(request.vase)
        else { return false }
        pending = nil
        do {
            guard samples.count == request.rings + 1 else { throw SceneError.invalidField("samples") }
            var i = 0
            let section = try request.vase.profile(rings: request.rings) { _, _, _, _ in
                defer { i += 1 }
                return samples[i]
            }
            let geometry = Geometry.lathe(profile: section, segments: Int(request.vase.segments))
            let mesh = try geometry.mesh().subdivided(levels: node.subdivision)
            let changed = request.source != active?.request.source
            let generation = (active?.generation ?? 0) &+ (changed ? 1 : 0)
            active = LiveShape(
                path: path, generation: generation, request: request, geometry: geometry, mesh: mesh)
            return true
        } catch {
            diagnostic = String(describing: error)
            throw error
        }
    }
}
