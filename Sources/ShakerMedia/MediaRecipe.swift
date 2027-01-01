import Foundation

public enum MediaFailure: LocalizedError, Equatable {
    case invalidSource, invalidEffect, frozen, invalidImage, invalidAudio, limit
    case invalidResource, missingResource, embeddingLimit
    case invalidSpectrum, silentAudio, shortAudio, invalidSoundName

    public var errorDescription: String? {
        switch self {
        case .invalidSource: "Use a single ShakerMedia recipe with literal parameters."
        case .invalidEffect: "Check the effect’s parameters and position."
        case .frozen: "Unfreeze this recipe before editing."
        case .invalidSpectrum: "Check the oscillator, noise band and envelope values. Times must increase within the sound."
        case .silentAudio: "There’s no audible signal to analyze. Choose another sound."
        case .shortAudio: "Choose a sound with at least 16 sample frames."
        case .invalidSoundName: "Start the name with A–Z. Use up to 64 letters (A–Z, a–z) and numbers."
        case .invalidImage: "Choose an uncompressed 24-bit BMP or a valid RGB image."
        case .invalidAudio: "Choose a mono or stereo WAV at 8–96 kHz with 8-, 16-, 24- or 32-bit PCM or 32- or 64-bit float samples."
        case .invalidResource: "Use a relative BMP or WAV path in the package’s Resources directory."
        case .missingResource: "Open the complete package with its original media resource."
        case .embeddingLimit: "Only BMP or WAV data up to 64 KiB can be embedded in Swift. For larger files, open a writable package with a Resources folder in Shaker."
        case .limit: "This asset exceeds the editor’s size or effect limit."
        }
    }
}

public protocol MediaInput: Equatable, Sendable {
    associatedtype Effect: Equatable & Sendable
    associatedtype Output: Sendable
    static var initial: Self { get }
    var embedded: Bool { get }
    func render(_ effects: [Effect]) throws -> Output
    func validateRecipe(_ effects: [Effect]) throws
    static func storing(_ output: Output) -> Self
    var resourcePath: String? { get }
    func validateReference(_ effects: [Effect]) throws
    static func decodingResource(_ bytes: Data) throws -> Self
    static func embeddingImport(_ data: Data) throws -> Self
}

public extension MediaInput {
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
        try recipe.validate()
        return recipe
    }

    public func render() throws -> Input.Output {
        if let frozen {
            let output = resolvedFrozen ?? frozen
            if output.resourcePath != nil { throw MediaFailure.missingResource }
            guard output.embedded else { throw MediaFailure.invalidSource }
            return try output.render([])
        }
        return try (resolved ?? source).render(effects)
    }

    /// Read the input before effects, including a linked resource that the
    /// host has already resolved. This does not reload the original file.
    public func renderInput() throws -> Input.Output {
        try (resolved ?? source).render([])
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
        return Self(source: source, effects: effects, frozen: Input.storing(try render()), resolved: resolved)
    }

    public func unfreeze() -> Self { Self(source: source, effects: effects, frozen: nil, resolved: resolved) }

    public func flatten() throws -> Self {
        Self(source: Input.storing(try render()))
    }

    private func validateReferences() throws {
        if source.resourcePath != nil { try source.validateReference(effects) }
        if let frozen, let path = frozen.resourcePath {
            try frozen.validateReference([])
            guard path != source.resourcePath else { throw MediaFailure.invalidResource }
        } else if frozen?.embedded == false { throw MediaFailure.invalidSource }
    }

    func validate() throws {
        try validateReferences()
        // Indexing a Swift file never requests access to its resources.
        if source.resourcePath != nil, resolved == nil {
            if let frozen, frozen.embedded { _ = try frozen.render([]) }
            return
        }
        if frozen == nil {
            try (resolved ?? source).validateRecipe(effects)
            return
        }
        let output = try (resolved ?? source).render(effects)
        if frozen?.resourcePath != nil, resolvedFrozen == nil { return }
        if let frozen, (resolvedFrozen ?? frozen) != Input.storing(output) { throw MediaFailure.invalidSource }
    }
}

extension Array where Element == UInt8 {
    func u16(_ at: Int) -> Int { Int(self[at]) | (Int(self[at + 1]) << 8) }
    func u32(_ at: Int) -> Int { u16(at) | (u16(at + 2) << 16) }
    mutating func put16(_ n: Int) {
        append(UInt8(truncatingIfNeeded: n))
        append(UInt8(truncatingIfNeeded: n >> 8))
    }
    mutating func put32(_ n: Int) {
        put16(n)
        put16(n >> 16)
    }
}
