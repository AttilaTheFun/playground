import Foundation

public protocol MediaInput: Equatable, Sendable {
    associatedtype Effect: Equatable & Sendable
    associatedtype Output: Sendable
    static var initial: Self { get }
    var embedded: Bool { get }
    /// A self-contained render, including a vector drawing or an oscillator bank.
    var isSnapshot: Bool { get }
    /// Tool output may vary across hosts and algorithm revisions. Validate
    /// the saved value independently, including after downstream effects.
    static func containsAnalysis(_ effects: [Effect]) -> Bool
    /// Prefer an editable Swift value to a raster or recording for this chain.
    func keepsModel(after effects: [Effect]) -> Bool
    func materializing(_ effects: [Effect]) throws -> Self
    func render(_ effects: [Effect]) throws -> Output
    func validateRecipe(_ effects: [Effect]) throws
    static func storing(_ output: Output) -> Self
    var resourcePath: String? { get }
    func validateReference(_ effects: [Effect]) throws
    static func decodingResource(_ bytes: Data) throws -> Self
    static func embeddingImport(_ data: Data) throws -> Self
}

public extension MediaInput {
    var isSnapshot: Bool { embedded }
    static func containsAnalysis(_ effects: [Effect]) -> Bool { false }
    func keepsModel(after effects: [Effect]) -> Bool { false }
    func materializing(_ effects: [Effect]) throws -> Self { .storing(try render(effects)) }
    func validateRecipe(_ effects: [Effect]) throws { _ = try render(effects) }
    var resourcePath: String? { nil }
    func validateReference(_ effects: [Effect]) throws { throw MediaFailure.invalidResource }
    static func decodingResource(_ bytes: Data) throws -> Self { throw MediaFailure.invalidResource }
}

public typealias ImageRecipe = MediaRecipe<ImageInput>
public typealias AudioRecipe = MediaRecipe<AudioInput>

/// Each returned value is one independent undo step. The original input and ordered
/// effects survive freezing. Only an explicit flatten replaces them with a rendered asset.
public struct MediaRecipe<Input: MediaInput>: Sendable, Equatable {
    public let source: Input
    public let effects: [Input.Effect]
    public let frozen: Input?
    public var isFrozen: Bool { frozen != nil }
    public var resourcePath: String? { source.resourcePath ?? frozen?.resourcePath }
    public var resourcePaths: [String] { [source.resourcePath, frozen?.resourcePath].compactMap { $0 } }
    // Canonical decoded input for this host snapshot. Never serialized in source.
    private let resolved: Input?
    private let resolvedFrozen: Input?
    // The source, effect order, resolved inputs and snapshot are immutable.
    // Validation is local to that exact value. Never serialize this bit.
    private var checkedSnapshot = false

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.source == rhs.source && lhs.effects == rhs.effects && lhs.frozen == rhs.frozen
            && lhs.resolved == rhs.resolved && lhs.resolvedFrozen == rhs.resolvedFrozen
    }

    public init(source: Input = .initial, effects: [Input.Effect] = [], frozen: Input? = nil) {
        self.init(source: source, effects: effects, frozen: frozen, resolved: nil)
    }

    private init(source: Input, effects: [Input.Effect], frozen: Input?, resolved: Input?, resolvedFrozen: Input? = nil) {
        self.source = source
        self.effects = effects
        self.frozen = frozen
        self.resolved = resolved
        self.resolvedFrozen = resolvedFrozen
    }

    /// Validate both references before requesting any bytes from the host.
    /// The host owns the package grant and must refuse nonmembers and symlinks.
    public func resolving(_ read: (String) throws -> Data) throws -> Self {
        guard resourcePath != nil else { return self }
        try validateReferences()
        func load(_ path: String) throws -> Input {
            let bytes = try read(path)
            guard bytes.count <= MediaDocument.resourceByteLimit else { throw MediaFailure.limit }
            return try Input.decodingResource(bytes)
        }
        let input = try source.resourcePath.map(load)
        let output = try frozen?.resourcePath.map(load)
        let recipe = Self(source: source, effects: effects, frozen: frozen, resolved: input, resolvedFrozen: output)
        return try recipe.checked()
    }

    public func render() throws -> Input.Output {
        if let frozen {
            let output = resolvedFrozen ?? frozen
            if output.resourcePath != nil { throw MediaFailure.missingResource }
            guard output.isSnapshot else { throw MediaFailure.invalidSource }
            return try output.render([])
        }
        return try (resolved ?? source).render(effects)
    }

    /// Read the input before effects, including a linked resource that the
    /// host has already resolved. This does not reload the original file.
    public func renderInput() throws -> Input.Output {
        try (resolved ?? source).render([])
    }

    /// The argument a tool at this position receives, without downstream effects.
    public func beforeEffect(at index: Int) throws -> Self {
        guard effects.indices.contains(index) || index == effects.count else { throw MediaFailure.invalidEffect }
        return try replacing(effects: Array(effects.prefix(index)))
    }

    /// Prepare only the resolved media for an isolated renderer. No project
    /// paths, directory permissions or handles cross the worker boundary.
    public func selfContained() throws -> Self {
        let copy = Self(source: resolved ?? source, effects: effects, frozen: resolvedFrozen ?? frozen)
        guard copy.resourcePaths.isEmpty else { throw MediaFailure.missingResource }
        return copy
    }

    public var keepsModel: Bool {
        if let snapshot = resolvedFrozen ?? frozen { return snapshot.isSnapshot && !snapshot.embedded }
        return (resolved ?? source).keepsModel(after: effects)
    }

    public func replacing(source: Input) throws -> Self {
        guard !isFrozen else { throw MediaFailure.frozen }
        let next = Self(source: source, effects: effects, frozen: nil, resolved: source == self.source ? resolved : nil)
        try next.validate()
        return next
    }

    public func replacing(effects: [Input.Effect]) throws -> Self {
        guard !isFrozen else { throw MediaFailure.frozen }
        let next = Self(source: source, effects: effects, frozen: nil, resolved: resolved)
        try next.validate()
        return next
    }

    public func freeze() throws -> Self {
        guard !isFrozen else { return self }
        return try freezing((resolved ?? source).materializing(effects))
    }

    /// The host has already materialized this exact recipe in an isolated
    /// worker. Keep its original resource grant for a subsequent Unfreeze.
    @_spi(ShakerAnalysis)
    public func freezing(_ snapshot: Input) throws -> Self {
        guard !isFrozen else { throw MediaFailure.frozen }
        guard snapshot.isSnapshot else { throw MediaFailure.invalidSource }
        try snapshot.validateRecipe([])
        var copy = Self(source: source, effects: effects, frozen: snapshot, resolved: resolved)
        copy.checkedSnapshot = true
        return copy
    }

    public func unfreeze() -> Self { Self(source: source, effects: effects, frozen: nil, resolved: resolved) }

    public func flatten() throws -> Self {
        if let snapshot = resolvedFrozen ?? frozen {
            guard snapshot.isSnapshot else { throw MediaFailure.missingResource }
            return Self(source: snapshot)
        }
        return Self(source: try (resolved ?? source).materializing(effects))
    }

    private func validateReferences() throws {
        if source.resourcePath != nil { try source.validateReference(effects) }
        if let frozen, let path = frozen.resourcePath {
            try frozen.validateReference([])
            guard path != source.resourcePath else { throw MediaFailure.invalidResource }
        } else if frozen?.isSnapshot == false { throw MediaFailure.invalidSource }
    }

    /// Verify imported results once per immutable value and resource resolution.
    func checked() throws -> Self {
        try validate()
        var copy = self
        if frozen != nil, source.resourcePath == nil || resolved != nil,
           frozen?.resourcePath == nil || resolvedFrozen != nil {
            copy.checkedSnapshot = true
        }
        return copy
    }

    func validate() throws {
        if checkedSnapshot { return }
        try validateReferences()
        // Indexing a Swift file never requests access to its resources.
        if source.resourcePath != nil, resolved == nil {
            if let frozen, frozen.isSnapshot { try frozen.validateRecipe([]) }
            return
        }
        if frozen == nil {
            try (resolved ?? source).validateRecipe(effects)
            return
        }
        let original = resolved ?? source
        if Input.containsAnalysis(effects) {
            try original.validateRecipe(effects)
            // Indexing may precede a separate grant for the saved output.
            if frozen?.resourcePath != nil, resolvedFrozen == nil { return }
            guard let snapshot = resolvedFrozen ?? frozen, snapshot.isSnapshot else {
                throw MediaFailure.invalidSource
            }
            try snapshot.validateRecipe([])
            return
        }
        if frozen?.resourcePath != nil, resolvedFrozen == nil { return }
        if let snapshot = resolvedFrozen ?? frozen {
            let expected = snapshot.embedded
                ? Input.storing(try original.render(effects))
                : try original.materializing(effects)
            guard expected == snapshot else { throw MediaFailure.invalidSource }
        }
    }
}
