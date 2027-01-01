import Foundation

/// Import replaces the input and retains the ordered effects. Freeze retains
/// both. Flatten starts a new recipe with the rendered asset as its only input.
public enum MediaAssetAction: Equatable, Sendable {
    case freeze, flatten
    /// The original 24-bit BMP or uncompressed WAV, before applying any effects.
    case importSource(Data)
}

public extension RGBImage {
    /// Keep a supported original BMP byte for byte. The host can supply a
    /// decoder for other formats, such as ImageIO for JPEG or PNG.
    static func importBMP(_ data: Data, converting decode: (Data) throws -> RGBImage) throws -> Data {
        guard data.count <= 16 * 1024 * 1024 else { throw MediaFailure.limit }
        if data.starts(with: "BM".utf8), (try? RGBImage(bmp: data)) != nil { return data }
        return try decode(data).bmp()
    }
}

public extension MediaInput {
    internal static func checkEmbeddingSize(_ data: Data) throws {
        guard data.count <= 64 * 1024 else { throw MediaFailure.embeddingLimit }
    }

    /// Explicit fallback for hosts without writable resources. Apply this cap
    /// to the decoded BMP or WAV before allocating a base64 source literal.
    static func embeddingImport(_ data: Data) throws -> Self {
        try checkEmbeddingSize(data)
        return try decodingResource(data)
    }
}

/// A proposed asset and recipe. The host must publish and verify the bytes,
/// then resolve the new document, before committing its Swift source.
public struct MediaAsset: Sendable {
    public let path: String
    public let bytes: Data
    public let document: MediaDocument

    public init(_ action: MediaAssetAction, document current: MediaDocument, path: String) throws {
        guard !current.resourcePaths.contains(path) else { throw MediaFailure.invalidResource }
        func output<Input: MediaInput>(_ recipe: MediaRecipe<Input>, _ reference: Input,
                                       encode: (Input.Output) -> Data) throws -> (MediaRecipe<Input>, Data) {
            try reference.validateReference([])
            switch action {
            case .importSource(let data):
                guard data.count <= MediaDocument.resourceByteLimit else { throw MediaFailure.limit }
                let imported = try recipe.replacing(source: reference)
                // Preflight the whole chain. A trim can be invalid for a shorter recording.
                _ = try imported.resolving { _ in data }
                return (imported, data)
            case .freeze:
                guard !recipe.isFrozen else { throw MediaFailure.frozen }
                try recipe.validate()
                let frozen = MediaRecipe(source: recipe.source, effects: recipe.effects, frozen: reference)
                return (frozen, try encode(recipe.render()))
            case .flatten:
                try recipe.validate()
                return (MediaRecipe(source: reference), try encode(recipe.render()))
            }
        }
        self.path = path
        switch current {
        case .image(let input):
            let (recipe, data) = try output(input, .resource(path)) { $0.bmp() }
            document = .image(recipe)
            bytes = data
        case .audio(let input):
            let (recipe, data) = try output(input, .resource(path)) { $0.wav() }
            document = .audio(recipe)
            bytes = data
        }
        guard bytes.count <= MediaDocument.resourceByteLimit else { throw MediaFailure.limit }
    }
}
